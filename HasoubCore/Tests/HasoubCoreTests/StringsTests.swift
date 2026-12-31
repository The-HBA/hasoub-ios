import XCTest
@testable import HasoubCore

/// Every English text the screens show has its Arabic, with the same places for values.
final class StringsTests: XCTestCase {
    private let app = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App")

    private func matches(_ pattern: String, _ text: String) -> [[String]] {
        let regex = try! NSRegularExpression(pattern: pattern)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { m in
            (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "" }
        }
    }

    private func arabic() throws -> [String: String] {
        let text = try String(contentsOf: app.appendingPathComponent("ar.lproj/Localizable.strings"), encoding: .utf8)
        var out: [String: String] = [:]
        for m in matches(#"(?m)^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$"#, text) {
            XCTAssertNil(out[m[1]], "twice: \(m[1])")
            out[m[1]] = m[2]
        }
        return out
    }

    private func escaped(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    func testArabicHasEveryText() throws {
        let ar = try arabic()
        var keys = Set<String>()
        let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)!
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for m in matches(#"\bT\("((?:[^"\\]|\\.)*)""#, text) { keys.insert(m[1]) }
        }
        XCTAssertGreaterThan(keys.count, 50)
        // Texts that live in the core.
        for s in ShortcutGuide.steps + [ShortcutGuide.trigger] + ExportRange.allCases.map(\.title) { keys.insert(escaped(s)) }
        for status in [0, 302, 401, 403, 413, 422, 429] { keys.insert(escaped(IngestOutcome.explain(status))) }
        if case .retry(let reason) = IngestOutcome.from(status: 200, body: nil, sent: 1) { keys.insert(escaped(reason)) }
        for key in keys.sorted() {
            guard let value = ar[key] else { XCTFail("no Arabic for: \(key)"); continue }
            XCTAssertEqual(matches("%@", key).count, matches(#"%(\d\$)?@"#, value).count, key)
        }
    }
}
