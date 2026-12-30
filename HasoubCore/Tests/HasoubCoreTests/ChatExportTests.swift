import XCTest
@testable import HasoubCore

final class ChatSelectionTests: XCTestCase {
    func testWantedNames() {
        XCTAssertEqual(ChatSelection.wanted(" Alpha | |beta|"), ["Alpha", "beta"])
    }

    func testPositionsAreOneBasedCaseInsensitiveContains() throws {
        let names = ["ALPHA-SHOP", "someone", "", "Beta", "alpha"]
        let r = try ChatSelection.select(names: names, wanted: ["alpha", "BETA"], count: 5)
        XCTAssertEqual(r, .init(positions: [1, 4, 5], openedAll: false))
    }

    func testOneTextWithLines() throws {
        let r = try ChatSelection.select(names: ["x\r\n\nalpha"], wanted: ["alpha"], count: 3)
        XCTAssertEqual(r, .init(positions: [3], openedAll: false))
    }

    func testDroppedNamesOpenEverything() throws {
        let r = try ChatSelection.select(names: ["alpha", "x"], wanted: ["alpha"], count: 3)
        XCTAssertEqual(r, .init(positions: [1, 2, 3], openedAll: true))
        XCTAssertEqual(try ChatSelection.select(names: [], wanted: ["alpha"], count: 1).positions, [1])
    }

    func testFailures() {
        func failure(_ names: [String], _ wanted: [String], _ count: Int) -> ChatSelection.Failure? {
            do { _ = try ChatSelection.select(names: names, wanted: wanted, count: count); return nil }
            catch { return error as? ChatSelection.Failure }
        }
        XCTAssertEqual(failure(["a"], [], 1), .noWantedNames)
        XCTAssertEqual(failure([], ["a"], -1), .badCount(-1))
        XCTAssertEqual(failure([], ["a"], 500), .noNames(count: 500))
        XCTAssertEqual(failure(["a", "b"], ["a"], 1), .tooManyNames(names: 2, count: 1))
        XCTAssertNil(failure([], ["a"], 0))
    }
}

final class ChatExportTests: XCTestCase {
    private var directory: URL!
    private let utc = TimeZone(identifier: "UTC")!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func message(_ t: Double, _ text: String, chat: String = "Alpha") -> ExportMessage {
        ExportMessage(date: Date(timeIntervalSince1970: t), chat: chat, text: text)
    }

    private func text(_ export: ChatExport) async throws -> String {
        try String(contentsOf: try await export.buildFile(timeZone: utc).url, encoding: .utf8)
    }

    func testLayoutOrderAndDuplicates() async throws {
        let export = ChatExport(directory: directory)
        try await export.start()
        for m in [message(60, "second\nline two"), message(0, "first"), message(60, "second\nline two"),
                  message(120, "first"), message(120.5, "first")] {
            try await export.add(m)
        }
        let built = try await export.buildFile(timeZone: utc)
        XCTAssertEqual(built.summary, ExportSummary(count: 4, first: Date(timeIntervalSince1970: 0),
                                                     last: Date(timeIntervalSince1970: 120.5)))
        XCTAssertEqual(built.url.lastPathComponent, "chat-export.txt")
        let out = try await text(export)
        XCTAssertEqual(out, """
        1970-01-01 00:00:00 | Alpha
        first
        ----------
        1970-01-01 00:01:00 | Alpha
        second
        line two
        ----------
        1970-01-01 00:02:00 | Alpha
        first
        ----------
        1970-01-01 00:02:00 | Alpha
        first
        ----------

        """)
    }

    func testStartAndDeleteEmptyTheExport() async throws {
        let export = ChatExport(directory: directory)
        try await export.add(message(1, "a"))
        try await export.start()
        var left = try await export.messages()
        XCTAssertTrue(left.isEmpty)
        try await export.add(message(1, "a"))
        try await export.delete()
        left = try await export.messages()
        XCTAssertTrue(left.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testPageStateAndChatCheckOnAdd() async throws {
        let export = ChatExport(directory: directory)
        try await export.start()
        let end = Date(timeIntervalSince1970: 500)
        let r = try await export.select(names: ["Alpha", "Other"], wanted: "alp", count: 3, pageEnd: end)
        XCTAssertTrue(r.openedAll)
        let kept = try await export.add(message(1, "a"))
        let skipped = try await export.add(message(2, "b", chat: "Other"))
        XCTAssertEqual(kept, .added)
        XCTAssertEqual(skipped, .otherChat)
        // A second instance reads what the first wrote.
        let state = try await ChatExport(directory: directory).state()
        XCTAssertEqual(state.pages, 1)
        XCTAssertEqual(state.messagesLookedAt, 3)
        XCTAssertEqual(state.pagesOpenedInFull, 1)
        XCTAssertEqual(state.reached, end)
        XCTAssertEqual(state.chatNames, ["Alpha": 1, "Other": 1])
    }

    func testFullPageThatDoesNotAdvanceFails() async throws {
        let export = ChatExport(directory: directory)
        let end = Date(timeIntervalSince1970: 500)
        _ = try await export.select(names: ["a", "b"], wanted: "a", count: 2, pageEnd: end, pageSize: 2)
        do {
            _ = try await export.select(names: ["a", "b"], wanted: "a", count: 2, pageEnd: end, pageSize: 2)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ChatSelection.Failure, .notAdvancing)
        }
    }

    func testCutOffLineDoesNotSwallowTheNext() async throws {
        let export = ChatExport(directory: directory)
        try await export.add(message(1, "a"))
        let log = directory.appendingPathComponent("messages.jsonl")
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"cut".utf8))
        try handle.close()
        try await export.add(message(2, "b"))
        let texts = try await export.messages().map(\.text)
        XCTAssertEqual(texts, ["a", "b"])
    }

    func testTensOfThousandsStayFast() async throws {
        let export = ChatExport(directory: directory)
        try await export.start()
        let began = Date()
        for i in 0..<30_000 {
            try await export.add(message(Double(i), "invented message number \(i)"))
        }
        let summary = try await export.buildFile(timeZone: utc).summary
        XCTAssertEqual(summary.count, 30_000)
        let took = Date().timeIntervalSince(began)
        print("30000 appends and one build: \(took) s")
        XCTAssertLessThan(took, 60)
    }
}
