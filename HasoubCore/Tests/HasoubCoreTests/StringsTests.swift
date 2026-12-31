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

    /// Arabic changes a noun with its number, so a changing number stands after a label: "الرسائل: 5".
    func testArabicCountsAreLabels() throws {
        for (key, value) in try arabic() {
            let plain = value.unicodeScalars.filter { !(0x2066...0x2069).contains($0.value) }
            let found = matches("%([0-9]\\$)?@ (رسال|رسائل|محادث|مر[ةا]|يوم|أيام|تصدير)", String(String.UnicodeScalarView(plain)))
            XCTAssertTrue(found.isEmpty, "\(key): \(value)")
        }
    }

    /// Only the page notification may start the automation.
    func testTheResultNotificationNeverStartsTheShortcut() throws {
        let ar = try arabic()
        for title in ["Hasoub export", ar["Hasoub export"] ?? ""] {
            XCTAssertFalse(title.lowercased().contains(PageNotification.title), title)
        }
        let intents = try String(contentsOf: app.appendingPathComponent("Intents/ExportIntents.swift"), encoding: .utf8)
        XCTAssertEqual(matches(#"content\.title = (.*)"#, intents).map { $0[1] }, ["PageNotification.title", #"T("Hasoub export")"#])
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
        for status in [0, 302, 400, 401, 403, 404, 413, 418, 422, 429, 500, 502, 503] {
            keys.insert(escaped(IngestOutcome.translatable(IngestOutcome.explain(status)).key))
        }
        if case .retry(let reason) = IngestOutcome.from(status: 200, body: nil, sent: 1) { keys.insert(escaped(reason)) }
        for key in keys.sorted() {
            guard let value = ar[key] else { XCTFail("no Arabic for: \(key)"); continue }
            XCTAssertEqual(matches("%@", key).count, matches(#"%(\d\$)?@"#, value).count, key)
        }
    }
}
