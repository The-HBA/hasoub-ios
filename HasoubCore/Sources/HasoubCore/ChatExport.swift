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
    public var job: ImportJob?
    /// Messages handed over, doubles from overlapping pages included.
    public var saved = 0
    /// Handed over but not understood (wrong wiring, or a date in another format).
    public var unreadable = 0

    public init() {}
}

public struct ExportSummary: Equatable, Sendable {
    public var count: Int
    public var first: Date?
    public var last: Date?
}

/// What starting a new export would delete.
public enum Replacing: Equatable, Sendable {
    case nothing
    case export(URL, ExportSummary)
    /// Something is stored but cannot be read, so it cannot be counted or saved first.
    case unreadable
}

public enum AddOutcome: Equatable, Sendable {
    case added
    case otherChat
    case unreadable
    /// The export was deleted while a run was still going.
    case noExport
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

    /// Throws away the previous export and starts a new one.
    public func start(wanted: [String], from: Date, to: Date) throws {
        try delete()
        try prepare()
        var state = ExportState()
        state.job = ImportJob(wanted: wanted, start: from, end: to)
        try save(state)
    }

    /// Changes the job and stores it before the result is used.
    public func withJob<T: Sendable>(_ change: @Sendable (inout ImportJob) -> T) throws -> T? {
        var state = try load()
        guard var job = state.job else { return nil }
        let result = change(&job)
        state.job = job
        try prepare()
        try save(state)
        return result
    }

    public func delete() throws {
        cached = nil
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    /// One message as the Shortcut hands it over.
    @discardableResult
    public func add(handedOver text: String) throws -> AddOutcome {
        var state = try load()
        guard state.job != nil else { return .noExport }
        let now = Date()
        guard let message = ImportMessage.parse(text) else {
            // A locked phone hands over empty messages; that run is read again.
            if state.job?.held != true { state.unreadable += 1 }
            state.job?.note(readable: false, now: now)
            try save(state)
            return .unreadable
        }
        let outcome = try add(message)
        if outcome == .added {
            state.saved += 1
            state.job?.note(readable: true, now: now)
            try save(state)
        } else {
            state.job?.touch(now: now)
            try save(state)
        }
        return outcome
    }

    /// Appends one message. Overlapping pages may add it twice; the text file keeps it once.
    @discardableResult
    public func add(_ message: ExportMessage) throws -> AddOutcome {
        guard let wanted = try load().job?.wanted else { return .noExport }
        try prepare()
        if !ChatNames.matches(message.chat, wanted) { return .otherChat }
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

    /// Also true for an export of an older version of the app, whose state cannot be read.
    public func hasMessages() -> Bool {
        FileManager.default.fileExists(atPath: log.path)
    }

    public func replacing() -> Replacing {
        guard hasMessages() else { return .nothing }
        guard let built = try? buildFile(), built.summary.count > 0 else { return .unreadable }
        return .export(built.url, built.summary)
    }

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
