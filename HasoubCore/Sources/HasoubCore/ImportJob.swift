import Foundation

/// The sender names of an export, and how a chat name is compared with them.
public enum Senders {
    /// Split at "|", trimmed, empty ones left out.
    public static func parse(_ text: String) -> [String] {
        text.split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Case-insensitive "contains" against any of the wanted names.
    public static func matches(_ name: String, _ wanted: [String]) -> Bool {
        wanted.contains { name.range(of: $0, options: .caseInsensitive) != nil }
    }

    /// The same rule as a pattern for the Shortcuts action Match Text.
    public static func pattern(_ wanted: [String]) -> String {
        guard !wanted.isEmpty else { return "(?!)" }    // matches nothing
        return "(?i)" + wanted.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
    }
}

/// Reads a long history one page per Shortcut run. The app owns the dates: iOS asks again for every
/// further page that one run shares, and a date taken from a message would count as shared data too.
///
/// A page is a date window. A window with too many messages is halved and asked again, so no message
/// date is needed to find the next page.
public struct ImportJob: Codable, Equatable, Sendable {
    /// The Limit of the Shortcut's Find Message action.
    public static let pageLimit = 500
    static let firstWindow: TimeInterval = 7 * 86_400
    static let longestWindow: TimeInterval = 90 * 86_400
    static let shortestWindow: TimeInterval = 2
    /// Runs that may start on one page without finishing it before the export pauses.
    static let maxAttempts = 4

    public enum Phase: String, Codable, Sendable { case waiting, asked, reading, split }
    public enum Next: Equatable, Sendable { case nothing, page, done }

    public private(set) var wanted: [String]
    public private(set) var start: Date
    public private(set) var end: Date
    public private(set) var from: Date
    public private(set) var window: TimeInterval
    public private(set) var phase = Phase.waiting
    public private(set) var attempts = 0
    public private(set) var running = true
    public private(set) var finished = false
    /// Stopped by itself because one page failed again and again.
    public private(set) var stuck = false
    public private(set) var pages = 0
    public private(set) var lookedAt = 0
    /// Windows that could not be made short enough: they may hold more than the limit.
    public private(set) var overfull = 0
    private var pageCount = 0

    public init(wanted: [String], start: Date, end: Date) {
        self.wanted = wanted
        self.start = start
        self.end = end
        from = start
        window = Self.firstWindow
        if start >= end { running = false; finished = true }
    }

    var to: Date { min(from.addingTimeInterval(window), end) }

    public var progress: Double {
        let all = end.timeIntervalSince(start)
        return all <= 0 ? 1 : min(1, max(0, from.timeIntervalSince(start) / all))
    }

    /// A run begins: the date to search after. Idle: a date in the future, so nothing is found.
    public mutating func beginPage(now: Date) -> Date {
        guard running else { return now.addingTimeInterval(86_400) }
        attempts += 1
        if attempts > Self.maxAttempts {
            running = false
            stuck = true
            return now.addingTimeInterval(86_400)
        }
        // The last run on this page did not finish: try a smaller one.
        if attempts > 1 { window = max(Self.shortestWindow, window / 2) }
        phase = .asked
        return from.addingTimeInterval(-1)
    }

    /// The date to search before. One second of overlap on both sides; doubles are dropped later.
    public func pageEnd(now: Date) -> Date {
        running ? to.addingTimeInterval(1) : now.addingTimeInterval(86_400 + 1)
    }

    /// How many messages were found: the positions to open, none when the window must be split.
    public mutating func positions(count: Int) -> [Int] {
        guard running, phase == .asked, count >= 0 else { return [] }
        let length = to.timeIntervalSince(from)
        if count >= Self.pageLimit {
            if length > Self.shortestWindow {
                window = max(Self.shortestWindow, length / 2)
                phase = .split
                return []
            }
            overfull += 1
        }
        pageCount = count
        phase = .reading
        return count == 0 ? [] : Array(1...count)
    }

    /// The run ended. Only a page that was read moves the export forward.
    public mutating func finishPage() -> Next {
        guard running else { return .nothing }
        switch phase {
        case .waiting, .asked:
            return .nothing
        case .split:
            attempts = 0
            phase = .waiting
            return .page
        case .reading:
            from = to
            pages += 1
            lookedAt += pageCount
            attempts = 0
            phase = .waiting
            if pageCount < Self.pageLimit / 3 { window = min(Self.longestWindow, window * 2) }
            if from >= end {
                running = false
                finished = true
                return .done
            }
            return .page
        }
    }

    public mutating func pause() { running = false }

    public mutating func resume() {
        guard !finished else { return }
        running = true
        stuck = false
        attempts = 0
        phase = .waiting
    }
}

/// The one Text the Shortcut hands over per message: {"chat": ..., "date": ISO 8601, "body": ...}.
public enum ImportMessage {
    public static func parse(_ text: String) -> ExportMessage? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let chat = object["chat"] as? String,
              let date = (object["date"] as? String).flatMap(date(_:)) else { return nil }
        return ExportMessage(date: date, chat: chat, text: object["body"] as? String ?? "")
    }

    static func date(_ raw: String) -> Date? {
        // An Arabic region may write Arabic digits.
        let text = String(String.UnicodeScalarView(raw.unicodeScalars.map { c in
            switch c.value {
            case 0x0660...0x0669: return Unicode.Scalar(c.value - 0x0660 + 0x30)!
            case 0x06F0...0x06F9: return Unicode.Scalar(c.value - 0x06F0 + 0x30)!
            default: return c
            }
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        var found = iso.date(from: text)
        if found == nil {
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            found = iso.date(from: text)
        }
        // A year far off means another calendar: refuse it instead of filing it wrongly.
        guard let found, found > Date(timeIntervalSince1970: 946_684_800),
              found < Date(timeIntervalSince1970: 4_102_444_800) else { return nil }
        return found
    }
}
