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
    /// iOS keeps data readable for some seconds after a lock, and the news may arrive late.
    static let lockDoubt: TimeInterval = 60
    static let lockGrace: TimeInterval = 15
    /// When to try again after a lock, in case the unlock itself starts nothing.
    static let lockRetries: [TimeInterval] = [60, 300, 900, 1_800, 3_600, 7_200, 14_400, 28_800]
    /// Limits this round and this high are the ones typed into Find Message by mistake.
    static let smallestSuspect = 10
    /// This many stretches that stopped at one count, and held no more in halves, clear that count.
    /// One is not enough: a stretch may hold exactly as many as a real limit.
    static let witnessesNeeded = 3

    public enum Phase: String, Codable, Sendable { case waiting, asked, reading, split }
    public enum Next: Equatable, Sendable { case nothing, page, done, failed, held }
    public enum Problem: String, Codable, Sendable { case noNames, unreadable }

    public private(set) var wanted: [String]
    public private(set) var start: Date
    public private(set) var end: Date
    public private(set) var from: Date
    public private(set) var window: TimeInterval
    public private(set) var phase = Phase.waiting
    public private(set) var attempts = 0
    /// The phone was locked: nothing is read, and nothing counts as empty, until a run finds it unlocked.
    public private(set) var held = false
    /// Ended by the user before the last date. What was read stays.
    public private(set) var stopped = false
    /// The latest date ever reached; `from` may go back to read something again.
    public private(set) var reached: Date
    private var holds = 0
    /// The runs that found nothing in the last minute, with what was counted before each.
    private var recentEmpty: [Done] = []
    /// When the last dates were first read as empty; they are read once more before finishing.
    private var tailEmptyAt: Date?
    /// When the app last heard the phone lock, until it hears the unlock.
    private var lockedAt: Date?
    /// The highest count one run returned, and how often halves proved that it was no limit.
    private var highest = 0
    private var witnesses = 0
    /// The limit Find Message was shown to have: halves held more than the whole stretch returned.
    private var confirmed: Int?
    private var probe: Probe?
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
    public private(set) var lastActivity: Date?
    /// A Shortcut run took a page and has not finished it. A lock or a pause does not end the run itself.
    private var inRun = false

    /// Such a run may still hand over messages. One silent for `quietTime` is taken for dead.
    public func runIsLive(now: Date) -> Bool {
        inRun && lastActivity.map { abs(now.timeIntervalSince($0)) < Self.quietTime } == true
    }

    /// The current page has asked for its messages, so what is handed over now is its own.
    public var takesMessages: Bool { inRun && phase == .reading }

    var isInRun: Bool { inRun }

    private struct Done: Codable, Equatable, Sendable {
        var from: Date
        var at: Date
        var pages: Int
        var lookedAt: Int
    }

    /// A stretch that returned a suspicious count, being read again in parts.
    private struct Probe: Codable, Equatable, Sendable {
        var from: Date
        var to: Date
        var count: Int
        var found = 0
        var runs = 0
    }

    /// `lastPage` is random, so a run left over from an earlier export never holds a valid number.
    public init(wanted: [String], start: Date, end: Date, lastPage: Int = .random(in: 1...900_000) * 1_000) {
        page = lastPage
        self.wanted = wanted
        self.start = start
        self.end = end
        from = start
        reached = start
        window = Self.firstWindow
        if start >= end { running = false; finished = true }
    }

    var to: Date { min(from.addingTimeInterval(window), end, probe?.to ?? end) }

    /// 0 to 100. It never goes back, and says 100 only when everything was read.
    public var percent: Int {
        if finished { return 100 }
        let all = end.timeIntervalSince(start)
        return all <= 0 ? 0 : min(99, max(0, Int(reached.timeIntervalSince(start) / all * 100)))
    }

    /// The limit Find Message seems to have instead of the one asked for.
    public var cutOffAt: Int? { confirmed }

    /// How long to wait before the next run: the second read of the last dates must come late enough
    /// for news of a lock to have arrived.
    public func waitBeforeNext(now: Date) -> TimeInterval {
        tailEmptyAt.map { max(1, Self.lockGrace + 1 - now.timeIntervalSince($0)) } ?? 1
    }

    public var retryDelays: [TimeInterval] {
        Array(Self.lockRetries.dropFirst(min(max(holds - 1, 0), Self.lockRetries.count - 1)))
    }

    /// The phone has just locked.
    public mutating func noteLock(now: Date) {
        lockedAt = now
        hold(now: now)
    }

    public mutating func noteUnlock() { lockedAt = nil }

    /// Locked so recently that iOS may still say the data is readable.
    public func lockIsFresh(now: Date) -> Bool {
        lockedAt.map { abs(now.timeIntervalSince($0)) < Self.lockGrace } ?? false
    }

    /// The phone is locked or was just now. The current run is void; what it saved is kept.
    private mutating func hold(now: Date) {
        guard !finished else { return }
        if running {
            held = true
            phase = .waiting
            attempts = 0
        }
        tailEmptyAt = nil
        // Empty results just before may already have been the lock's doing: go back to the earliest.
        if let first = recentEmpty.first(where: { abs(now.timeIntervalSince($0.at)) < Self.lockDoubt }) {
            from = first.from
            pages = first.pages
            lookedAt = first.lookedAt
            witnesses = 0
            // What is read again would be added up twice; a real limit starts a new check by itself.
            probe = nil
        }
        recentEmpty = []
    }

    /// A run begins and gets its page number, 0 when there is nothing to do. Only the run holding the
    /// current number can choose positions or finish, so a late run never moves another run's page.
    public mutating func beginPage(now: Date, locked: Bool = false) -> Int {
        guard running else { return 0 }
        begun = true
        if locked || lockIsFresh(now: now) {
            hold(now: now)
            holds += 1
            return 0
        }
        held = false
        holds = 0
        if let tailEmptyAt, abs(now.timeIntervalSince(tailEmptyAt)) < Self.lockGrace { return 0 }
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
        inRun = true
        pageUnreadable = 0
        lastActivity = now
        return page
    }

    /// The date to search after. Idle: a date in the future, so nothing is found.
    /// One second of overlap on both sides; doubles are dropped later.
    public func pageStart(now: Date) -> Date {
        running && !held ? from.addingTimeInterval(-1) : now.addingTimeInterval(86_400)
    }

    public func pageEnd(now: Date) -> Date {
        running && !held ? to.addingTimeInterval(1) : now.addingTimeInterval(86_400 + 1)
    }

    /// The positions of the chosen chats' messages, none when the window must be split.
    public mutating func positions(page number: Int, count: Int, names: [String], now: Date,
                                   locked: Bool = false) -> [Int] {
        if locked { hold(now: now) }
        guard running, number == page, phase == .asked, count >= 0 else { return [] }
        lastActivity = now
        pageCount = count
        let names = names.count == count ? names : ChatNames.lines(names)
        for name in names where seen.count < Self.maxSeen {
            let name = ChatNames.clean(name)
            if !name.isEmpty && !seen.contains(name) { seen.append(name) }
        }
        if names.count != count && names.allSatisfy(\.isEmpty) && count >= Self.namesExpected && count < Self.pageLimit {
            problem = .noNames
            phase = .reading
            return []
        }
        if isCutOff(count) {
            let length = to.timeIntervalSince(from)
            if length > Self.shortestWindow {
                tailEmptyAt = nil
                if probe == nil && confirmed == nil && count < Self.pageLimit {
                    probe = Probe(from: from, to: to, count: count)
                }
                window = max(Self.shortestWindow, length / 2)
                phase = .split
                return []
            }
            overfull += 1
        }
        phase = .reading
        if count == 0 { return [] }
        if names.count == count {
            return names.enumerated().compactMap { ChatNames.matches($1, wanted) ? $0 + 1 : nil }
        }
        // Shortcuts may drop empty names, which shifts later positions: open all, `add` checks each.
        openedInFull += 1
        return Array(1...count)
    }

    /// Whether a run with this many messages may have left some out. A round count that no run has
    /// passed yet could be a lower limit in the Shortcut, so those dates are read again in parts.
    /// If the parts hold no more, it was none; `finishPage` adds them up.
    private mutating func isCutOff(_ count: Int) -> Bool {
        if count > highest {
            highest = count
            witnesses = 0
            confirmed = nil
            probe = nil
        }
        if count >= Self.pageLimit || count == confirmed { return true }
        return count == highest && count >= Self.smallestSuspect && count % 5 == 0
            && witnesses < Self.witnessesNeeded
    }

    /// The run is still working, even if the message was not wanted.
    mutating func touch(now: Date) { lastActivity = now }

    /// A message of the page arrived.
    mutating func note(readable: Bool, now: Date) {
        lastActivity = now
        if readable { savedAny = true } else { pageUnreadable += 1 }
    }

    /// The run ended. Only the page it read moves the export forward.
    public mutating func finishPage(_ number: Int, now: Date = Date(), locked: Bool = false) -> Next {
        if number == page { inRun = false }
        if locked { hold(now: now) }
        guard running, number == page else { return .nothing }
        if held { return .held }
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
            if to >= end && pageCount == 0 && tailEmptyAt == nil {
                // A lock may not have been heard of yet: read the newest dates once more.
                tailEmptyAt = now
                recentEmpty.append(Done(from: from, at: now, pages: pages, lookedAt: lookedAt))
                attempts = 0
                phase = .waiting
                return .page
            }
            tailEmptyAt = nil
            recentEmpty.removeAll { abs(now.timeIntervalSince($0.at)) >= Self.lockDoubt }
            if pageCount == 0 {
                recentEmpty.append(Done(from: from, at: now, pages: pages, lookedAt: lookedAt))
            }
            probe?.found += pageCount
            if pageCount > 0 { probe?.runs += 1 }
            from = to
            reached = max(reached, from)
            pages += 1
            lookedAt += pageCount
            attempts = 0
            phase = .waiting
            var held = pageCount
            if let done = probe, from >= done.to {
                probe = nil
                // The parts overlap by two seconds, which may count a message twice at each joint.
                if done.found > done.count + done.runs - 1 {
                    confirmed = done.count
                } else {
                    // No limit: go on as if the whole stretch had been taken the first time.
                    witnesses += 1
                    window = done.to.timeIntervalSince(done.from)
                    held = done.found
                }
            }
            // Inside a stretch being read again, its own count is the most a run is trusted with.
            if held < (confirmed ?? probe?.count ?? Self.pageLimit) / 3 {
                window = min(Self.longestWindow, window * 2)
            }
            if from >= end {
                running = false
                finished = true
                return .done
            }
            return .page
        }
    }

    public mutating func pause() {
        running = false
        held = false
    }

    /// Ends the export here. `resume` still goes on from the same date.
    public mutating func stop() {
        guard !finished else { return }
        pause()
        stopped = true
    }

    public mutating func resume() {
        guard !finished else { return }
        running = true
        stopped = false
        held = false
        stuck = false
        problem = nil
        attempts = 0
        phase = .waiting
    }
}

/// Which screen of the export to open.
public enum ExportScreen: Equatable, Sendable {
    case setup, progress, finished

    public static func of(job: ImportJob?, hasMessages: Bool) -> ExportScreen {
        guard let job else { return hasMessages ? .finished : .setup }
        return job.finished || job.stopped ? .finished : .progress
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
        // Added after 0.4.0.
        held = try c.decodeIfPresent(Bool.self, forKey: .held) ?? false
        stopped = try c.decodeIfPresent(Bool.self, forKey: .stopped) ?? false
        reached = try c.decodeIfPresent(Date.self, forKey: .reached) ?? from
        holds = try c.decodeIfPresent(Int.self, forKey: .holds) ?? 0
        recentEmpty = try c.decodeIfPresent([Done].self, forKey: .recentEmpty) ?? []
        tailEmptyAt = try c.decodeIfPresent(Date.self, forKey: .tailEmptyAt)
        lockedAt = try c.decodeIfPresent(Date.self, forKey: .lockedAt)
        highest = try c.decodeIfPresent(Int.self, forKey: .highest) ?? 0
        witnesses = try c.decodeIfPresent(Int.self, forKey: .witnesses) ?? 0
        confirmed = try c.decodeIfPresent(Int.self, forKey: .confirmed)
        probe = try c.decodeIfPresent(Probe.self, forKey: .probe)
        inRun = try c.decodeIfPresent(Bool.self, forKey: .inRun) ?? false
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
