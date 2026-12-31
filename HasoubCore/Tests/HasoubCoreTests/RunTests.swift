import XCTest
@testable import HasoubCore

/// "Save import message" carries only the text, never which export it is for. So an export takes messages only for
/// a page that has asked for them, and no other one begins while a run is still going.
final class RunTests: XCTestCase {
    private var root: URL!
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("run-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func text(_ body: String) -> String {
        #"{"chat":"a","date":"2023-11-14T22:13:25Z","body":"\#(body)"}"#
    }

    private func start(_ export: ChatExport, at seconds: Double = 0) async throws {
        try await export.start(wanted: ["a"], from: t0, to: t0.addingTimeInterval(3600), now: t0.addingTimeInterval(seconds))
    }

    /// One run up to "Messages to read"; returns its page number.
    private func ask(_ export: ChatExport, now: Date = Date()) async throws -> Int {
        try await export.withJob { job in
            let page = job.beginPage(now: now)
            _ = job.positions(page: page, count: 1, names: ["a"], now: now)
            return page
        }!
    }

    private func end(_ export: ChatExport, _ page: Int) async throws {
        _ = try await export.withJob { $0.finishPage(page) }
    }

    private func refused(_ work: () async throws -> Void) async -> Bool {
        do { try await work(); return false } catch { return error as? ExportBusy == ExportBusy() }
    }

    /// A is stopped with a run still going, B is wanted.
    func testARunInFlightNeverWritesIntoAnotherExport() async throws {
        let export = ChatExport(directory: root.appendingPathComponent("chat-export"))
        try await start(export)
        try await export.add(ExportMessage(date: t0, chat: "a", text: "b0"))
        let b = await export.list()[0].id
        try await start(export, at: 100)
        let page = try await ask(export)
        try await export.add(handedOver: text("a1"))
        _ = try await export.withJob { $0.pause() }

        let resumed = await refused { try await export.resume(b) }
        XCTAssertTrue(resumed)
        let started = await refused { try await self.start(export, at: 200) }
        XCTAssertTrue(started)
        let a = await export.list().first { $0.isCurrent }!.id
        let deleted = await refused { try await export.delete(a) }
        XCTAssertTrue(deleted)

        // The run goes on, ends, and only then may B continue.
        let second = try await export.add(handedOver: text("a2"))
        XCTAssertEqual(second, .added)
        try await end(export, page)
        try await export.resume(b)
        let texts = try await export.messages().map(\.text)
        XCTAssertEqual(texts, ["b0"])
    }

    /// A run that died says nothing; after five quiet minutes it no longer holds anything up.
    func testADeadRunStopsBlocking() async throws {
        let export = ChatExport(directory: root.appendingPathComponent("chat-export"))
        try await start(export)
        _ = try await ask(export, now: Date().addingTimeInterval(-ImportJob.quietTime - 1))
        try await start(export, at: 100)
    }

    func testALockDoesNotMakeTheRunCountAsEnded() async throws {
        let export = ChatExport(directory: root.appendingPathComponent("chat-export"))
        try await start(export)
        _ = try await ask(export)
        _ = try await export.withJob { $0.noteLock(now: Date()) }
        let started = await refused { try await self.start(export, at: 100) }
        XCTAssertTrue(started)
    }

    func testPauseAndContinueDoNotForgetTheRunInFlight() async throws {
        let export = ChatExport(directory: root.appendingPathComponent("chat-export"))
        try await start(export)
        _ = try await ask(export)
        _ = try await export.withJob { $0.pause(); $0.resume() }
        _ = try await export.withJob { $0.pause() }
        let started = await refused { try await self.start(export, at: 100) }
        XCTAssertTrue(started)
    }

    /// Until its own page has asked, an export takes nothing: what arrives belongs to an older run.
    func testMessagesAreRefusedUntilThePageAsksAndReadAgain() async throws {
        let export = ChatExport(directory: root.appendingPathComponent("chat-export"))
        try await start(export)
        var outcome = try await export.add(handedOver: text("stale"))
        XCTAssertEqual(outcome, .notNow)
        let page = try await export.withJob { $0.beginPage(now: Date()) }!
        outcome = try await export.add(handedOver: text("stale"))
        XCTAssertEqual(outcome, .notNow)
        let bad = try await export.add(handedOver: "x")
        XCTAssertEqual(bad, .notNow)
        _ = try await export.withJob { $0.positions(page: page, count: 1, names: ["a"], now: Date()) }
        outcome = try await export.add(handedOver: text("mine"))
        XCTAssertEqual(outcome, .added)
        let state = try await export.state()
        XCTAssertEqual(state.saved, 1)
        XCTAssertEqual(state.unreadable, 0)

        // Paused and continued: the old run's messages wait for the new page, which reads the same dates again.
        let from = state.job?.from
        _ = try await export.withJob { $0.pause(); $0.resume() }
        outcome = try await export.add(handedOver: text("late"))
        XCTAssertEqual(outcome, .notNow)
        let again = try await export.state().job?.from
        XCTAssertEqual(again, from)
    }
}
