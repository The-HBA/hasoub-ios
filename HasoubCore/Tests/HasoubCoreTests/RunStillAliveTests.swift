import XCTest
@testable import HasoubCore

final class RunStillAliveTests: XCTestCase {
    private var root: URL!
    private var slot: URL { root.appendingPathComponent("chat-export") }
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    override func setUp() { root = FileManager.default.temporaryDirectory.appendingPathComponent("r-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func text(_ body: String, _ at: Date) -> String {
        "{\"chat\":\"a\",\"date\":\"\(ISO8601DateFormatter().string(from: at))\",\"body\":\"\(body)\"}"
    }
    private func open(_ e: ChatExport, _ now: Date) async throws {
        _ = try await e.withJob { j -> Int in
            let p = j.beginPage(now: now); _ = j.positions(page: p, count: 3, names: ["a","a","a"], now: now); return p }
    }

    /// A run that goes on through a lock is still handing over: no other export may begin.
    func testRunAliveThroughALockBlocksAnotherExport() async throws {
        let e = ChatExport(directory: slot), now = Date().addingTimeInterval(-600)
        try await e.start(wanted: ["a"], from: t0, to: t0.addingTimeInterval(3600))
        try await open(e, now)
        _ = try await e.add(handedOver: text("A1", t0.addingTimeInterval(1)))
        _ = try await e.withJob { $0.noteLock(now: now); $0.touch(now: now) }   // as if 10 minutes have passed since
        // the run is still going and hands over now, 10 minutes later
        let late = try await e.add(handedOver: text("A2", t0.addingTimeInterval(2)))
        XCTAssertEqual(late, .notNow)
        do {
            try await e.start(wanted: ["a"], from: t0.addingTimeInterval(90_000), to: t0.addingTimeInterval(99_000))
            try await open(e, Date())
            _ = try await e.add(handedOver: text("A3-old", t0.addingTimeInterval(3)))
            let got = try await e.messages().map(\.text)
            XCTAssertEqual(got, [], "a message of the old export landed in the new one")
        } catch is ExportBusy {}
    }
}
