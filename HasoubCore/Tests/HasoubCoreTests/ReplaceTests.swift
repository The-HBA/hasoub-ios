import XCTest
@testable import HasoubCore

final class ReplaceTests: XCTestCase {
    private var directory: URL!
    private var log: URL { directory.appendingPathComponent("messages.jsonl") }

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("replace-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    func testWhatStartingWouldReplace() async throws {
        let export = ChatExport(directory: directory)
        var found = await export.replacing()
        XCTAssertEqual(found, .nothing)
        try await export.start(wanted: ["a"], from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 1000))
        try await export.add(ExportMessage(date: Date(timeIntervalSince1970: 5), chat: "a", text: "x"))
        found = await export.replacing()
        guard case .export(_, let summary) = found else { return XCTFail("\(found)") }
        XCTAssertEqual(summary.count, 1)
    }

    func testAnExportThatCannotBeReadIsNotTakenForNone() async throws {
        let export = ChatExport(directory: directory)
        // Something is there, but it cannot be read.
        try FileManager.default.createDirectory(at: log, withIntermediateDirectories: true)
        var found = await export.replacing()
        XCTAssertEqual(found, .unreadable)
        try FileManager.default.removeItem(at: log)
        try Data("damaged\n".utf8).write(to: log)
        found = await export.replacing()
        XCTAssertEqual(found, .unreadable)
    }
}
