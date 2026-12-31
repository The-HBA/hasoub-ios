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
    /// Added in 0.6, so missing in an export of an older version.
    public var id: String?
    public var createdAt: Date?
    public var completedAt: Date?

    public init() {}

    /// Read to the end and not one message met: never true when any message was handed over.
    public var nothingFound: Bool { job?.finished == true && job?.lookedAt == 0 && saved == 0 && unreadable == 0 }
}

public struct ExportSummary: Equatable, Sendable {
    public var count: Int
    public var first: Date?
    public var last: Date?
}

public enum AddOutcome: Equatable, Sendable {
    case added
    case otherChat
    case unreadable
    /// The export was deleted while a run was still going.
    case noExport
    /// The current page has not asked for messages, so this one belongs to an older run. The export it was for
    /// never counted that page, and reads those dates again.
    case notNow
}

/// A Shortcut run is still going, so no other export may begin yet: its messages would land there.
public struct ExportBusy: Error, Equatable, Sendable {
    public init() {}
}

/// The chat export on disk: messages are appended one JSON line each (the file is never rewritten
/// per message), and the readable text file is built from them when asked for.
public actor ChatExport {
    public static let fileName = "chat-export.txt"
    public static let separator = "----------"

    /// Where the current export is, the one the Shortcut writes to. Version 0.5 had only this one.
    let directory: URL
    /// The other exports the app keeps, one folder each.
    let kept: URL
    private var log: URL { Self.log(directory) }
    private var stateFile: URL { Self.stateFile(directory) }
    var cached: ExportState?

    static func log(_ folder: URL) -> URL { folder.appendingPathComponent("messages.jsonl") }
    static func stateFile(_ folder: URL) -> URL { folder.appendingPathComponent("state.json") }

    public init(directory: URL) {
        self.directory = directory
        kept = directory.deletingLastPathComponent()
            .appendingPathComponent(directory.lastPathComponent + ".kept", isDirectory: true)
    }

    // MARK: writing

    /// Starts a new export. The one before is kept (see ExportLibrary).
    public func start(wanted: [String], from: Date, to: Date, now: Date = Date()) throws {
        try setAside()
        try prepare()
        var state = ExportState()
        state.id = UUID().uuidString
        state.createdAt = now
        state.job = ImportJob(wanted: wanted, start: from, end: to)
        try save(state)
    }

    /// Changes the job and stores it before the result is used.
    public func withJob<T: Sendable>(_ change: @Sendable (inout ImportJob) -> T) throws -> T? {
        var state = try load()
        guard var job = state.job else { return nil }
        let wasFinished = job.finished
        let result = change(&job)
        state.job = job
        let completed = job.finished && !wasFinished
        if completed { state.completedAt = Date() }
        try prepare()
        try save(state)
        // Only now that the new one is complete may the oldest go.
        if completed { prune() }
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
        guard let job = state.job else { return .noExport }
        let now = Date()
        guard job.takesMessages else {
            // Held or paused, but its run still hands over: it is alive, so no other export may begin.
            if job.isInRun {
                state.job?.touch(now: now)
                try save(state)
            }
            return .notNow
        }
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

    public func state() throws -> ExportState { try load() }

    /// Every message of the current export once, oldest first. "The same" means same date, chat and text.
    public func messages() throws -> [ExportMessage] { try Self.read(directory) }

    static func read(_ folder: URL) throws -> [ExportMessage] {
        let log = Self.log(folder)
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

    /// Builds chat-export.txt of the current export and returns where it is, with its summary.
    public func buildFile(timeZone: TimeZone = .current) throws -> (url: URL, summary: ExportSummary) {
        try prepare()
        return try build(in: directory, timeZone: timeZone)
    }

    func build(in folder: URL, timeZone: TimeZone) throws -> (url: URL, summary: ExportSummary) {
        let list = try Self.read(folder)
        let textFile = folder.appendingPathComponent(Self.fileName)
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

    func prepare() throws {
        guard !FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true      // covers everything inside
        try url.setResourceValues(values)
        #endif
    }

    func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }

    func load() throws -> ExportState {
        if let cached { return cached }
        guard FileManager.default.fileExists(atPath: stateFile.path) else { return ExportState() }
        // A read error (phone still locked) is thrown; a damaged file starts again.
        let data = try Data(contentsOf: stateFile)
        let state = (try? JSONDecoder().decode(ExportState.self, from: data)) ?? ExportState()
        cached = state
        return state
    }

    func save(_ state: ExportState) throws {
        try write(try JSONEncoder().encode(state), to: stateFile)
        cached = state
    }
}
