import Foundation

/// Chat names as Shortcuts hands them over, and how they are compared with the chosen ones.
public enum ChatNames {
    /// Without surrounding space, the invisible direction marks Messages may add, and case.
    static func key(_ name: String) -> String {
        clean(name).lowercased()
    }

    static func clean(_ name: String) -> String {
        String(String.UnicodeScalarView(name.unicodeScalars.filter {
            !(0x200E...0x200F).contains($0.value) && !(0x202A...0x202E).contains($0.value)
                && !(0x2066...0x2069).contains($0.value) && $0.value != 0x061C
        })).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The whole name must be the same, so choosing one chat never adds another with a longer name.
    public static func matches(_ name: String, _ wanted: [String]) -> Bool {
        let k = key(name)
        return !k.isEmpty && wanted.contains { key($0) == k }
    }

    /// Shortcuts may hand a list over as one text with a line per item.
    static func lines(_ names: [String]) -> [String] {
        guard names.count == 1 else { return names }
        return names[0].replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// Each name once, in the order received (newest chat first).
    static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return lines(names).map(clean).filter { !$0.isEmpty && seen.insert(key($0)).inserted }
    }
}

/// The list of chats to choose from, filled by the Shortcut when the app asks for it.
public actor ChatList {
    public struct Content: Codable, Equatable, Sendable {
        public var names: [String] = []
        public var scannedAt: Date?
        public var requestedAt: Date?
        public init() {}

        /// Asked for and still able to be answered.
        public func waiting(now: Date) -> Bool {
            guard let requestedAt else { return false }
            return abs(now.timeIntervalSince(requestedAt)) < ChatList.requestLasts
        }
    }

    /// A request nobody answered must not turn a later export run into a scan.
    static let requestLasts: TimeInterval = 600

    private let file: URL

    public init(file: URL) { self.file = file }

    public func content() throws -> Content {
        guard FileManager.default.fileExists(atPath: file.path) else { return Content() }
        let data = try Data(contentsOf: file)
        return (try? JSONDecoder().decode(Content.self, from: data)) ?? Content()
    }

    public func request(now: Date) throws {
        var c = try content()
        c.requestedAt = now
        try save(c)
    }

    public func cancelRequest() throws {
        var c = try content()
        c.requestedAt = nil
        try save(c)
    }

    /// What the Shortcut has to do in this run: "chats" or "messages".
    public func task(now: Date) throws -> String {
        try content().waiting(now: now) ? "chats" : "messages"
    }

    public func receive(_ names: [String], now: Date) throws {
        var c = Content()
        c.names = ChatNames.unique(names)
        c.scannedAt = now
        try save(c)
    }

    public func forget() throws { try save(Content()) }

    private func save(_ content: Content) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(content)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: [.atomic])
        #endif
        #if canImport(Darwin)
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        #endif
    }
}

/// The dates an export covers.
public enum ExportRange: String, CaseIterable, Sendable {
    case today, week, month, threeMonths, year, custom

    public var title: String {
        switch self {
        case .today: return "Today"
        case .week: return "Last 7 days"
        case .month: return "Last month"
        case .threeMonths: return "Last 3 months"
        case .year: return "Last year"
        case .custom: return "Choose dates"
        }
    }

    /// Whole days: from the start of the first day to the end of the last one, never past now.
    public func dates(now: Date, calendar: Calendar, from: Date, to: Date) -> (start: Date, end: Date) {
        func back(_ unit: Calendar.Component, _ n: Int) -> Date {
            calendar.startOfDay(for: calendar.date(byAdding: unit, value: -n, to: now) ?? now)
        }
        switch self {
        case .today: return (calendar.startOfDay(for: now), now)
        case .week: return (back(.day, 7), now)
        case .month: return (back(.month, 1), now)
        case .threeMonths: return (back(.month, 3), now)
        case .year: return (back(.year, 1), now)
        case .custom:
            let first = min(from, to), last = max(from, to)
            let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last)) ?? last
            // One second before midnight: the page search reaches one second further.
            return (calendar.startOfDay(for: first), min(next.addingTimeInterval(-1), now))
        }
    }
}
