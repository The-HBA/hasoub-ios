import Foundation

/// One exported message.
public struct ExportMessage: Codable, Hashable, Sendable {
    public var date: Date
    public var chat: String
    public var text: String

    public init(date: Date, chat: String, text: String) {
        self.date = date
        self.chat = chat
        self.text = text
    }
}

/// What is known about the current export apart from the messages themselves.
public struct ExportState: Codable, Equatable, Sendable {
    public static let maxChatNames = 2000

    /// The wanted names of the last page asked about; added messages are checked against them.
    public var wanted: [String] = []
    public var pages = 0
    public var messagesLookedAt = 0
    /// Pages whose every message had to be opened (see `ChatSelection`).
    public var pagesOpenedInFull = 0
    /// The last message date of the last page.
    public var reached: Date?
    /// Chat names seen in the pages, with their message counts, to find a sender's exact name.
    public var chatNames: [String: Int] = [:]

    public init() {}
}

public struct ExportSummary: Equatable, Sendable {
    public var count: Int
    public var first: Date?
    public var last: Date?
}

public enum AddOutcome: Equatable, Sendable {
    case added
    case otherChat
}

/// The chat export on disk: messages are appended one JSON line each (the file is never rewritten
/// per message), and the readable text file is built from them when asked for.
public actor ChatExport {
    public static let fileName = "chat-export.txt"
    public static let separator = "----------"

    private let directory: URL
    private var log: URL { directory.appendingPathComponent("messages.jsonl") }
    private var stateFile: URL { directory.appendingPathComponent("state.json") }
    private var textFile: URL { directory.appendingPathComponent(Self.fileName) }
    private var cached: ExportState?

    public init(directory: URL) {
        self.directory = directory
    }

    // MARK: writing

    /// Throws away the previous export.
    public func start() throws {
        try delete()
        try prepare()
        try save(ExportState())
    }

    public func delete() throws {
        cached = nil
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    /// One page of chat names: returns the positions the Shortcut should open.
    public func select(names: [String], wanted: String, count: Int, pageEnd: Date?, pageSize: Int = 500) throws -> ChatSelection.Result {
        let wantedNames = ChatSelection.wanted(wanted)
        let result = try ChatSelection.select(names: names, wanted: wantedNames, count: count)
        try prepare()
        var state = try load()
        if let pageEnd, count >= pageSize, state.reached == pageEnd { throw ChatSelection.Failure.notAdvancing }
        state.wanted = wantedNames
        if count > 0 {
            state.pages += 1
            state.messagesLookedAt += count
            if result.openedAll { state.pagesOpenedInFull += 1 }
            if let pageEnd { state.reached = pageEnd }
            for name in ChatSelection.normalize(names, count: count) where !name.isEmpty {
                if state.chatNames[name] != nil || state.chatNames.count < ExportState.maxChatNames {
                    state.chatNames[name, default: 0] += 1
                }
            }
        }
        try save(state)
        return result
    }

    /// Appends one message. Overlapping pages may add it twice; the text file keeps it once.
    @discardableResult
    public func add(_ message: ExportMessage) throws -> AddOutcome {
        try prepare()
        let wanted = try load().wanted
        if !wanted.isEmpty && !ChatSelection.matches(message.chat, wanted) { return .otherChat }
        var line = try JSONEncoder().encode(message)
        line.append(0x0A)
        if !FileManager.default.fileExists(atPath: log.path) {
            try write(Data(), to: log)
        }
        let handle = try FileHandle(forUpdating: log)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            // A line cut off by a crash must not swallow the next one.
            if try handle.read(upToCount: 1) != Data([0x0A]) { line.insert(0x0A, at: 0) }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: line)
        return .added
    }

    // MARK: reading

    public func state() throws -> ExportState { try load() }

    /// Every message once, oldest first. "The same" means same date, chat and text.
    public func messages() throws -> [ExportMessage] {
        guard FileManager.default.fileExists(atPath: log.path) else { return [] }
        let data = try Data(contentsOf: log)
        let decoder = JSONDecoder()
        var seen = Set<ExportMessage>()
        var all: [(Int, ExportMessage)] = []
        for line in data.split(separator: 0x0A) {
            guard let m = try? decoder.decode(ExportMessage.self, from: Data(line)) else { continue }
            if seen.insert(m).inserted { all.append((all.count, m)) }
        }
        all.sort { ($0.1.date, $0.0) < ($1.1.date, $1.0) }
        return all.map(\.1)
    }

    /// Builds chat-export.txt and returns where it is, with its summary.
    public func buildFile(timeZone: TimeZone = .current) throws -> (url: URL, summary: ExportSummary) {
        let list = try messages()
        try prepare()
        try write(Data(Self.render(list, timeZone: timeZone).utf8), to: textFile)
        return (textFile, ExportSummary(count: list.count, first: list.first?.date, last: list.last?.date))
    }

    public static func render(_ messages: [ExportMessage], timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        // Fixed, so a phone set to another calendar or 12-hour clock writes the same layout.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var out = ""
        for m in messages {
            out += "\(formatter.string(from: m.date)) | \(m.chat)\n\(m.text)\n\(separator)\n"
        }
        return out
    }

    // MARK: files

    private func prepare() throws {
        guard !FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true      // covers everything inside
        try url.setResourceValues(values)
        #endif
    }

    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }

    private func load() throws -> ExportState {
        if let cached { return cached }
        guard FileManager.default.fileExists(atPath: stateFile.path) else { return ExportState() }
        // A read error (phone still locked) is thrown; a damaged file starts again.
        let data = try Data(contentsOf: stateFile)
        let state = (try? JSONDecoder().decode(ExportState.self, from: data)) ?? ExportState()
        cached = state
        return state
    }

    private func save(_ state: ExportState) throws {
        try write(try JSONEncoder().encode(state), to: stateFile)
        cached = state
    }
}
