import Foundation

public struct ChatCount: Codable, Equatable, Sendable {
    public var name: String
    public var count: Int

    public init(name: String, count: Int) {
        self.name = name
        self.count = count
    }
}

/// One export the app keeps.
public struct KeptExport: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case complete
        /// Paused, stopped or still reading: it can be continued.
        case unfinished
        case unreadable
    }

    public var id: String
    /// When it was finished, or started.
    public var date: Date
    public var state: State
    /// The one the Shortcut writes to.
    public var isCurrent: Bool
    /// Reading right now, so what it holds is still changing.
    public var reading: Bool
    public var count: Int
    public var first: Date?
    public var last: Date?
    /// The chats with messages, most first.
    public var chats: [ChatCount]
    /// What it takes on the phone.
    public var bytes: Int
}

/// The last complete exports stay on the phone, and every one that can still be continued.
extension ChatExport {
    public static let keptLimit = 10

    private struct Summary: Codable {
        var size: Int
        var count: Int
        var first: Date?
        var last: Date?
        var chats: [ChatCount]
    }

    /// Newest first.
    public func list() -> [KeptExport] {
        var found = folders().compactMap { entry($0, current: false) }
        if worthKeeping(directory), let current = entry(directory, current: true) { found.append(current) }
        return found.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    public func messages(of id: String) throws -> [ExportMessage] {
        try Self.read(folder(of: id))
    }

    /// Builds the text file of one export, to save a copy of.
    public func file(of id: String, timeZone: TimeZone = .current) throws -> URL {
        try build(in: folder(of: id), timeZone: timeZone).url
    }

    /// An export ready to send. Anything that cannot be read says so, never that there is nothing.
    public func uploadPlan(of id: String) throws -> UploadPlan {
        let messages: [ExportMessage]
        do { messages = try self.messages(of: id) } catch { throw UploadFailure.cannotRead }
        if messages.isEmpty && size(Self.log(folder(of: id))) > 0 { throw UploadFailure.cannotRead }
        return UploadPlan(messages: messages)
    }

    private func requireNoRun() throws {
        if (try? load())?.job?.runIsLive(now: Date()) == true { throw ExportBusy() }
    }

    public func delete(_ id: String) throws {
        let folder = folder(of: id)
        if folder == directory {
            try requireNoRun()
            try delete()
        } else if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    /// Goes on with an unfinished export; the current one is kept.
    public func resume(_ id: String, now: Date = Date()) throws {
        let folder = folder(of: id)
        if folder != directory {
            guard FileManager.default.fileExists(atPath: folder.path) else { return }
            try setAside()
            try FileManager.default.moveItem(at: folder, to: directory)
            cached = nil
        }
        _ = try withJob { $0.resume() }
    }

    /// Makes room for another export: the current one moves to the kept ones, or goes if it holds nothing.
    func setAside() throws {
        cached = nil
        try requireNoRun()
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        guard worthKeeping(directory) else { return try delete() }
        var state = try load()
        state.job?.pause()
        if state.id == nil { state.id = UUID().uuidString }
        if state.createdAt == nil { state.createdAt = modified(Self.log(directory)) }
        try save(state)
        if !FileManager.default.fileExists(atPath: kept.path) {
            try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
            excludeFromBackup(kept)
        }
        try FileManager.default.moveItem(at: directory, to: kept.appendingPathComponent(state.id!, isDirectory: true))
        cached = nil
    }

    /// Removes complete exports beyond the last ten. Never an unfinished or unreadable one.
    func prune() {
        let complete = list().filter { $0.state == .complete && $0.count > 0 }
        for old in complete.dropFirst(Self.keptLimit) where !old.isCurrent { try? delete(old.id) }
    }

    func excludeFromBackup(_ folder: URL) {
        #if canImport(Darwin)
        var url = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        #endif
    }

    private func folders() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: kept.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.map { kept.appendingPathComponent($0, isDirectory: true) }
    }

    private func folder(of id: String) -> URL {
        if id == "current" || (try? load())?.id == id { return directory }
        // An id is a folder name, never a path.
        return kept.appendingPathComponent((id as NSString).lastPathComponent, isDirectory: true)
    }

    private func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private func size(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    private func files(in folder: URL) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.reduce(0) { $0 + size(folder.appendingPathComponent($1)) }
    }

    private func worthKeeping(_ folder: URL) -> Bool {
        let log = Self.log(folder)
        if FileManager.default.fileExists(atPath: log.path) && size(log) > 0 { return true }
        guard let job = state(in: folder)?.job else { return false }
        return !job.finished && job.pages > 0
    }

    private func state(in folder: URL) -> ExportState? {
        if folder == directory { return try? load() }
        guard let data = try? Data(contentsOf: Self.stateFile(folder)) else { return nil }
        return try? JSONDecoder().decode(ExportState.self, from: data)
    }

    private func entry(_ folder: URL, current: Bool) -> KeptExport? {
        var state = state(in: folder)
        // An export of an older version has no id of its own yet.
        if current, var old = state, old.id == nil {
            old.id = UUID().uuidString
            old.createdAt = modified(Self.log(folder))
            if (try? save(old)) != nil { state = old }
        }
        let summary = summary(of: folder)
        let job = state?.job
        let kind: KeptExport.State
        if summary == nil { kind = .unreadable }
        else if let job, !job.finished { kind = .unfinished }
        else { kind = .complete }
        return KeptExport(
            id: current ? state?.id ?? "current" : folder.lastPathComponent,
            date: state?.completedAt ?? state?.createdAt ?? modified(Self.log(folder)) ?? .distantPast,
            state: kind, isCurrent: current, reading: current && job?.running == true,
            count: summary?.count ?? 0, first: summary?.first, last: summary?.last, chats: summary?.chats ?? [],
            bytes: files(in: folder))
    }

    /// Counting means reading every message, so the answer is kept until the messages change.
    /// Nil when there is something that cannot be read.
    private func summary(of folder: URL) -> Summary? {
        let log = Self.log(folder), cache = folder.appendingPathComponent("summary.json")
        let size = size(log)
        if let data = try? Data(contentsOf: cache), let kept = try? JSONDecoder().decode(Summary.self, from: data),
           kept.size == size { return kept }
        guard let messages = try? Self.read(folder) else { return nil }
        if messages.isEmpty && size > 0 { return nil }
        var counts: [String: Int] = [:]
        for m in messages { counts[ChatNames.clean(m.chat), default: 0] += 1 }
        let chats = counts.map { ChatCount(name: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
        let summary = Summary(size: size, count: messages.count, first: messages.first?.date,
                              last: messages.last?.date, chats: chats)
        if let data = try? JSONEncoder().encode(summary) { try? write(data, to: cache) }
        return summary
    }
}

extension ChatNames {
    /// How many messages each chat had, from the exports on the phone. Exports overlap, so the largest counts.
    public static func counts(_ exports: [KeptExport]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for chat in exports.flatMap(\.chats) {
            let k = key(chat.name)
            counts[k] = max(counts[k] ?? 0, chat.count)
        }
        return counts
    }

    /// Most messages first; chats never exported stay in the phone's order (newest first).
    public static func sorted(_ names: [String], by counts: [String: Int]) -> [String] {
        var rows: [(name: String, count: Int, at: Int)] = []
        for (at, name) in names.enumerated() { rows.append((name, counts[key(name)] ?? 0, at)) }
        rows.sort { a, b in a.count != b.count ? a.count > b.count : a.at < b.at }
        return rows.map(\.name)
    }

    public static func count(of name: String, in counts: [String: Int]) -> Int? { counts[key(name)] }
}
