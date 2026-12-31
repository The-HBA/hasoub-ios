import XCTest
@testable import HasoubCore

/// The exports the app keeps: the last 10 complete ones, and every one that can still be continued.
final class LibraryTests: XCTestCase {
    private var root: URL!
    private var slot: URL { root.appendingPathComponent("chat-export") }
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func message(_ i: Int, _ chat: String = "a", _ text: String? = nil) -> ExportMessage {
        ExportMessage(date: t0.addingTimeInterval(Double(i)), chat: chat, text: text ?? "m\(i)")
    }

    /// Starts an export holding `messages` and, when `complete`, reads it to the end.
    private func make(_ export: ChatExport, _ messages: [ExportMessage], complete: Bool = true,
                      wanted: [String] = ["a", "b"], at: Int = 0) async throws {
        try await export.start(wanted: wanted, from: t0, to: t0.addingTimeInterval(3600),
                               now: t0.addingTimeInterval(Double(at) * 100))
        for m in messages { try await export.add(m) }
        if complete { try await finish(export) }
    }

    private func finish(_ export: ChatExport) async throws {
        for turn in 0..<20 {
            let now = t0.addingTimeInterval(10_000 + Double(turn) * 100)
            let done = try await export.withJob { job -> Bool in
                let page = job.beginPage(now: now)
                _ = job.positions(page: page, count: 0, names: [], now: now)
                return job.finishPage(page, now: now) == .done
            }
            if done == true { return }
        }
        XCTFail("the export did not finish")
    }

    func testStartingKeepsTheOneBefore() async throws {
        let export = ChatExport(directory: slot)
        try await make(export, [message(1)], at: 1)
        try await make(export, [message(2), message(3)], at: 2)
        let list = await export.list()
        XCTAssertEqual(list.map(\.count), [2, 1])
        XCTAssertEqual(list.map(\.isCurrent), [true, false])
        XCTAssertEqual(list.map(\.state), [.complete, .complete])
        let old = try await export.messages(of: list[1].id)
        XCTAssertEqual(old.map(\.text), ["m1"])
    }

    func testOnlyTheLastTenStayAndTheOldestGoesOnlyWhenTheNewOneIsComplete() async throws {
        let export = ChatExport(directory: slot)
        for i in 1...10 { try await make(export, [message(i)], at: i) }
        try await make(export, [message(11)], complete: false, at: 11)
        var list = await export.list()
        XCTAssertEqual(list.filter { $0.state == .complete }.count, 10, "nothing goes while the new one is unfinished")
        XCTAssertEqual(list.count, 11)
        try await finish(export)
        list = await export.list()
        XCTAssertEqual(list.count, 10)
        var texts: [String] = []
        for e in list { texts += try await export.messages(of: e.id).map(\.text) }
        XCTAssertEqual(texts, (2...11).reversed().map { "m\($0)" })
    }

    func testAnUnfinishedExportIsNeverDropped() async throws {
        let export = ChatExport(directory: slot)
        try await make(export, [message(0)], complete: false, at: 0)
        for i in 1...12 { try await make(export, [message(i)], at: i) }
        let list = await export.list()
        XCTAssertEqual(list.count, 11)
        let open = list.filter { $0.state == .unfinished }
        XCTAssertEqual(open.count, 1)
        let messages = try await export.messages(of: open[0].id)
        XCTAssertEqual(messages.map(\.text), ["m0"])
    }

    func testAnUnfinishedExportCanBeContinued() async throws {
        let export = ChatExport(directory: slot)
        try await make(export, [message(1)], complete: false, at: 1)
        try await make(export, [message(2)], complete: false, at: 2)
        let old = await export.list().first { !$0.isCurrent }!
        try await export.resume(old.id, now: t0)
        let job = try await export.state().job
        XCTAssertEqual(job?.running, true)
        try await export.add(message(3))
        let texts = try await export.messages().map(\.text)
        XCTAssertEqual(texts, ["m1", "m3"])
        let list = await export.list()
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.first { !$0.isCurrent }?.count, 1)
    }

    func testAnEmptyExportIsNotKeptAndPushesNothingOut() async throws {
        let export = ChatExport(directory: slot)
        for i in 1...10 { try await make(export, [message(i)], at: i) }
        try await make(export, [], at: 11)
        var list = await export.list()
        XCTAssertEqual(list.count, 10)
        try await make(export, [message(12)], complete: false, at: 12)
        list = await export.list()
        XCTAssertEqual(list.count, 11)
    }

    /// Version 0.5 kept one export in the folder, with a state that has no dates of its own.
    func testAnExportOfVersion05IsFoundAndKept() async throws {
        try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
        var line = try JSONEncoder().encode(message(1))
        line.append(0x0A)
        try line.write(to: slot.appendingPathComponent("messages.jsonl"))
        var job = ImportJob(wanted: ["a"], start: t0, end: t0.addingTimeInterval(60))
        job.pause()
        struct Old: Encodable { let job: ImportJob; let saved: Int; let unreadable: Int }
        try JSONEncoder().encode(Old(job: job, saved: 1, unreadable: 0))
            .write(to: slot.appendingPathComponent("state.json"))

        let export = ChatExport(directory: slot)
        var list = await export.list()
        XCTAssertEqual(list.map(\.count), [1])
        XCTAssertEqual(list.first?.state, .unfinished)
        try await make(export, [message(2)], at: 2)
        list = await export.list()
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.filter { $0.state == .unfinished }.map(\.count), [1])
    }

    func testAnExportThatCannotBeReadIsSetAsideNotDeleted() async throws {
        let export = ChatExport(directory: slot)
        try FileManager.default.createDirectory(at: slot.appendingPathComponent("messages.jsonl"),
                                                withIntermediateDirectories: true)
        try await make(export, [message(1)], at: 1)
        let list = await export.list()
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.filter { $0.state == .unreadable }.count, 1)
    }

    func testDelete() async throws {
        let export = ChatExport(directory: slot)
        try await make(export, [message(1)], at: 1)
        try await make(export, [message(2)], at: 2)
        for e in await export.list() { try await export.delete(e.id) }
        let list = await export.list()
        XCTAssertEqual(list, [])
        let job = try await export.state().job
        XCTAssertNil(job)
    }

    func testSummaryCountsChatsMostFirst() async throws {
        let export = ChatExport(directory: slot)
        try await make(export, [message(1, "a"), message(2, "b"), message(3, "b"), message(3, "b")])
        let entry = await export.list()[0]
        XCTAssertEqual(entry.count, 3)
        XCTAssertEqual(entry.chats, [ChatCount(name: "b", count: 2), ChatCount(name: "a", count: 1)])
        XCTAssertEqual(entry.first, message(1).date)
        XCTAssertEqual(entry.last, message(3).date)
        // Cached, and still right after more arrives.
        try await export.add(message(4, "a"))
        let again = await export.list()[0]
        XCTAssertEqual(again.count, 4)
    }

    func testTheTextFileOfAKeptExport() async throws {
        let export = ChatExport(directory: slot)
        try await make(export, [message(1, "a", "one")], at: 1)
        try await make(export, [message(2)], at: 2)
        let old = await export.list()[1]
        let url = try await export.file(of: old.id, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(url.lastPathComponent, "chat-export.txt")
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("| a\none\n----------\n"))
    }

    func testAnExportWithMessagesNeverSaysThatNoneWasFound() async throws {
        let export = ChatExport(directory: slot)
        try await export.start(wanted: ["a"], from: t0, to: t0.addingTimeInterval(3600))
        // Handed over, but the page that counted it never finished.
        let self0 = t0
        _ = try await export.withJob { job in
            let now = self0.addingTimeInterval(9_000)
            let page = job.beginPage(now: now)
            _ = job.positions(page: page, count: 1, names: ["a"], now: now)
        }
        try await export.add(handedOver: #"{"chat":"a","date":"2023-11-14T22:13:25Z","body":"x"}"#)
        try await finish(export)
        var state = try await export.state()
        XCTAssertEqual(state.job?.lookedAt, 0)
        XCTAssertFalse(state.nothingFound)

        try await export.start(wanted: ["a"], from: t0, to: t0.addingTimeInterval(3600))
        try await finish(export)
        state = try await export.state()
        XCTAssertTrue(state.nothingFound)
    }

    func testTheSpaceTheExportsTake() async throws {
        let export = ChatExport(directory: slot)
        try await make(export, [message(1)], at: 1)
        let small = await export.list()[0].bytes
        XCTAssertGreaterThan(small, 0)
        try await make(export, (0..<200).map { message($0) }, at: 2)
        let big = await export.list()[0].bytes
        XCTAssertGreaterThan(big, small)
    }

    func testAnExportThatCannotBeReadSaysSoBeforeSending() async throws {
        let export = ChatExport(directory: slot)
        try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
        try Data("damaged\n".utf8).write(to: slot.appendingPathComponent("messages.jsonl"))
        let id = await export.list()[0].id
        do { _ = try await export.uploadPlan(of: id); XCTFail() }
        catch { XCTAssertEqual(error as? UploadFailure, .cannotRead) }
        try FileManager.default.removeItem(at: slot.appendingPathComponent("messages.jsonl"))
        try FileManager.default.createDirectory(at: slot.appendingPathComponent("messages.jsonl"),
                                                withIntermediateDirectories: true)
        do { _ = try await export.uploadPlan(of: id); XCTFail() }
        catch { XCTAssertEqual(error as? UploadFailure, .cannotRead) }
    }

    func testChatsSortByHowManyMessagesAreKnown() {
        let sorted = ChatNames.sorted(["x", "Bee", "y", "cee"], by: ["bee": 3, "cee": 9])
        XCTAssertEqual(sorted, ["cee", "Bee", "x", "y"])
    }

    func testCountsAreTheLargestOfAnyExport() async throws {
        let export = ChatExport(directory: slot)
        try await make(export, [message(1), message(2)], at: 1)
        try await make(export, [message(1), message(3, "b")], at: 2)
        let counts = ChatNames.counts(await export.list())
        XCTAssertEqual(counts, ["a": 2, "b": 1])
    }
}
