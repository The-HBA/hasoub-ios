import Foundation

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
    /// With this many messages or more, no chat names at all means a wiring mistake.
    static let namesExpected = 10
    /// A run seen working this recently is still going, so another one must not take its page.
    static let quietTime: TimeInterval = 300

    public enum Phase: String, Codable, Sendable { case waiting, asked, reading, split }
    public enum Next: Equatable, Sendable { case nothing, page, done, failed }
    public enum Problem: String, Codable, Sendable { case noNames, unreadable }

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
    /// Pages whose names did not line up with their messages, so every message was opened.
    public private(set) var openedInFull = 0
    /// Why the export stopped by itself, when the Shortcut's wiring is the likely cause.
    public private(set) var problem: Problem?
    /// Chat names met on the pages, to find the right one when nothing matched.
    public private(set) var seen: [String] = []
    static let maxSeen = 300
    /// The Shortcut has run at least once for this export.
    public private(set) var begun = false
    private var pageCount = 0
    private var page: Int
    private var savedAny = false
    private var pageUnreadable = 0
    private var lastActivity: Date?

    /// `lastPage` is random, so a run left over from an earlier export never holds a valid number.
    public init(wanted: [String], start: Date, end: Date, lastPage: Int = .random(in: 1...900_000) * 1_000) {
        page = lastPage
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

    /// A run begins and gets its page number, 0 when there is nothing to do. Only the run holding the
    /// current number can choose positions or finish, so a late run never moves another run's page.
    public mutating func beginPage(now: Date) -> Int {
        guard running else { return 0 }
        begun = true
        if phase == .asked || phase == .reading, let lastActivity,
           abs(now.timeIntervalSince(lastActivity)) < Self.quietTime { return 0 }
        attempts += 1
        if attempts > Self.maxAttempts {
            running = false
            stuck = true
            return 0
        }
        // The last run on this page did not finish: try a smaller one.
        if attempts > 1 { window = max(Self.shortestWindow, window / 2) }
        phase = .asked
        page += 1
        pageUnreadable = 0
        lastActivity = now
        return page
    }

    /// The date to search after. Idle: a date in the future, so nothing is found.
    /// One second of overlap on both sides; doubles are dropped later.
    public func pageStart(now: Date) -> Date {
        running ? from.addingTimeInterval(-1) : now.addingTimeInterval(86_400)
    }

    public func pageEnd(now: Date) -> Date {
        running ? to.addingTimeInterval(1) : now.addingTimeInterval(86_400 + 1)
    }

    /// The positions of the chosen chats' messages, none when the window must be split.
    public mutating func positions(page number: Int, count: Int, names: [String], now: Date) -> [Int] {
        guard running, number == page, phase == .asked, count >= 0 else { return [] }
        lastActivity = now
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
        if count == 0 { return [] }
        let names = names.count == count ? names : ChatNames.lines(names)
        for name in names where seen.count < Self.maxSeen {
            let name = ChatNames.clean(name)
            if !name.isEmpty && !seen.contains(name) { seen.append(name) }
        }
        if names.count == count {
            return names.enumerated().compactMap { ChatNames.matches($1, wanted) ? $0 + 1 : nil }
        }
        if names.allSatisfy(\.isEmpty) && count >= Self.namesExpected {
            problem = .noNames
            return []
        }
        // Shortcuts may drop empty names, which shifts later positions: open all, `add` checks each.
        openedInFull += 1
        return Array(1...count)
    }

    /// The run is still working, even if the message was not wanted.
    mutating func touch(now: Date) { lastActivity = now }

    /// A message of the page arrived.
    mutating func note(readable: Bool, now: Date) {
        lastActivity = now
        if readable { savedAny = true } else { pageUnreadable += 1 }
    }

    /// The run ended. Only the page it read moves the export forward.
    public mutating func finishPage(_ number: Int) -> Next {
        guard running, number == page else { return .nothing }
        switch phase {
        case .waiting, .asked:
            return .nothing
        case .split:
            attempts = 0
            phase = .waiting
            return .page
        case .reading:
            if pageUnreadable > 0 && !savedAny { problem = .unreadable }
            if problem != nil {
                // Wrong wiring would otherwise run through the whole history and save nothing.
                running = false
                phase = .waiting
                return .failed
            }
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
        problem = nil
        attempts = 0
        phase = .waiting
    }
}

extension ImportJob {
    /// Fields added after 0.3.0 may be missing, so that an update keeps a paused export.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(wanted: try c.decode([String].self, forKey: .wanted),
                  start: try c.decode(Date.self, forKey: .start),
                  end: try c.decode(Date.self, forKey: .end),
                  lastPage: try c.decode(Int.self, forKey: .page))
        from = try c.decode(Date.self, forKey: .from)
        window = try c.decode(TimeInterval.self, forKey: .window)
        phase = try c.decode(Phase.self, forKey: .phase)
        attempts = try c.decode(Int.self, forKey: .attempts)
        running = try c.decode(Bool.self, forKey: .running)
        finished = try c.decode(Bool.self, forKey: .finished)
        stuck = try c.decode(Bool.self, forKey: .stuck)
        pages = try c.decode(Int.self, forKey: .pages)
        lookedAt = try c.decode(Int.self, forKey: .lookedAt)
        overfull = try c.decode(Int.self, forKey: .overfull)
        pageCount = try c.decode(Int.self, forKey: .pageCount)
        savedAny = try c.decode(Bool.self, forKey: .savedAny)
        pageUnreadable = try c.decode(Int.self, forKey: .pageUnreadable)
        lastActivity = try c.decodeIfPresent(Date.self, forKey: .lastActivity)
        openedInFull = try c.decodeIfPresent(Int.self, forKey: .openedInFull) ?? 0
        problem = try c.decodeIfPresent(Problem.self, forKey: .problem)
        seen = try c.decodeIfPresent([String].self, forKey: .seen) ?? []
        begun = try c.decodeIfPresent(Bool.self, forKey: .begun) ?? (pages > 0)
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
