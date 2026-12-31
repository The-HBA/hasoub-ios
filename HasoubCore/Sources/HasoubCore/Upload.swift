import Foundation

/// One export cut into the parts hasoub's `/ingest/upload/*` takes. The same messages always give
/// the same id and the same parts, so a broken upload goes on where it stopped.
public struct UploadPlan: Sendable {
    /// hasoub takes 10,000 messages and 16 MB a part; much smaller ones show progress and need little memory.
    public static let partMessages = 500
    public static let maxBytes = 256 * 1024
    /// The most hasoub takes of one export.
    public static let maxMessages = 200_000
    static let longestText = 100_000
    static let longestChat = 1024
    static let mostChats = 500

    public let id: String
    public let parts: [[ExportMessage]]
    public let count: Int
    private let first: Date?
    private let last: Date?
    private let chats: [String]

    public init(messages: [ExportMessage]) {
        var parts: [[ExportMessage]] = [], part: [ExportMessage] = [], bytes = 0
        var chats: [String: Int] = [:]
        var digest: [UInt8] = []
        for var m in messages {
            m.text = Self.cut(m.text, Self.longestText)
            m.chat = Self.cut(m.chat, Self.longestChat)
            // Room for the field names, the date and the escapes.
            let size = m.text.utf8.count + m.chat.utf8.count + 64
                + m.text.utf8.reduce(0) { $0 + ($1 == 0x0A || $1 == 0x22 || $1 == 0x5C ? 1 : 0) }
            if !part.isEmpty && (part.count == Self.partMessages || bytes + size > Self.maxBytes) {
                parts.append(part)
                part = []
                bytes = 0
            }
            part.append(m)
            bytes += size
            chats[m.chat, default: 0] += 1
            digest += SHA256.digest(Array("\(m.date.timeIntervalSinceReferenceDate)\u{1}\(m.chat)\u{1}\(m.text)".utf8))
        }
        if !part.isEmpty { parts.append(part) }
        self.parts = parts
        count = messages.count
        first = messages.first?.date
        last = messages.last?.date
        self.chats = chats.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(Self.mostChats).map(\.key)
        // The number goes up whenever the way of cutting changes.
        id = "p1-" + String(SHA256.hex(SHA256.digest(digest)).prefix(40))
    }

    /// hasoub counts code points.
    private static func cut(_ text: String, _ limit: Int) -> String {
        text.utf8.count <= limit ? text : String(String.UnicodeScalarView(text.unicodeScalars.prefix(limit)))
    }

    private func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    public func beginBody() throws -> Data {
        struct Body: Encodable { let id: String; let count: Int; let first: Date?; let last: Date?; let chats: [String] }
        return try encode(Body(id: id, count: count, first: first, last: last, chats: chats))
    }

    public func partBody(_ number: Int) throws -> Data {
        struct Body: Encodable { let id: String; let part: Int; let messages: [ExportMessage] }
        return try encode(Body(id: id, part: number, messages: parts[number]))
    }

    public func finishBody() throws -> Data {
        struct Body: Encodable { let id: String; let parts: Int }
        return try encode(Body(id: id, parts: parts.count))
    }
}

/// Why an export did not arrive. Each has its own words on the screen.
public enum UploadFailure: Error, Equatable, Sendable {
    case notPaired, offline, wrongToken
    /// 403: the proxy or the proxy secret.
    case refused
    /// hasoub before 0.2, or a proxy that lets only `/ingest` through.
    case serverTooOld
    case tooLarge, tooManyTries
    /// Three exports already wait in hasoub: one must be used or deleted there first.
    case tooManyWaiting
    /// hasoub no longer has the upload: deleted there, or older than the 14 days it waits.
    case dropped
    /// Something answered 200, but not hasoub.
    case notHasoub
    case empty
    /// The export on this phone cannot be read.
    case cannotRead
    case server(Int)
}

/// Sends an export: begin, the parts hasoub does not have yet, finish.
public struct Uploader {
    public typealias Send = (IngestRequest) async throws -> (Int, Data?)

    let pairing: Pairing
    let send: Send

    public init(pairing: Pairing, send: @escaping Send) {
        self.pairing = pairing
        self.send = send
    }

    private struct Begun: Decodable { let have_parts: [Int]; let complete: Bool }
    private struct Taken: Decodable { let part: Int; let messages: Int }
    private struct Finished: Decodable { let complete: Bool; let messages: Int }
    private struct Gaps: Decodable {
        struct Detail: Decodable { let missing: [Int] }
        let detail: Detail
    }

    /// `progress` gets the messages hasoub has and the messages in all. Returns how many were in the export.
    @discardableResult
    public func upload(_ plan: UploadPlan, progress: (Int, Int) -> Void) async throws -> Int {
        if plan.count == 0 { throw UploadFailure.empty }
        if plan.count > UploadPlan.maxMessages { throw UploadFailure.tooLarge }
        let begun: Begun = try read(try await post("begin", plan.beginBody()), step: "begin")
        if begun.complete {
            progress(plan.count, plan.count)
            return plan.count
        }
        var have = Set(begun.have_parts.filter { plan.parts.indices.contains($0) })
        var done = have.reduce(0) { $0 + plan.parts[$1].count }
        progress(done, plan.count)
        // hasoub may name parts as missing at the end; they are sent again, twice at most.
        for round in 0..<3 {
            for n in plan.parts.indices where !have.contains(n) {
                let answer = try await post("part", plan.partBody(n))
                let taken: Taken = try read(answer, step: "part")
                guard taken.part == n else { throw UploadFailure.notHasoub }
                have.insert(n)
                done = min(plan.count, done + plan.parts[n].count)
                progress(done, plan.count)
            }
            let answer = try await post("finish", plan.finishBody())
            if answer.0 == 409, round < 2, let body = answer.1,
               let gaps = try? JSONDecoder().decode(Gaps.self, from: body), !gaps.detail.missing.isEmpty {
                for n in gaps.detail.missing where plan.parts.indices.contains(n) {
                    have.remove(n)
                    done = max(0, done - plan.parts[n].count)
                }
                continue
            }
            let finished: Finished = try read(answer, step: "finish")
            guard finished.complete else { throw UploadFailure.notHasoub }
            return plan.count
        }
        throw UploadFailure.server(409)
    }

    private func post(_ step: String, _ body: Data) async throws -> (Int, Data?) {
        try Task.checkCancellation()
        var headers = pairing.headers
        headers["X-Auth-Token"] = pairing.token
        headers["Content-Type"] = "application/json"
        let request = IngestRequest(url: pairing.url.appendingPathComponent("upload").appendingPathComponent(step),
                                    headers: headers, body: body)
        do {
            return try await send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            throw UploadFailure.offline
        }
    }

    private func read<T: Decodable>(_ answer: (Int, Data?), step: String) throws -> T {
        switch answer.0 {
        case 200:
            guard let body = answer.1, let value = try? JSONDecoder().decode(T.self, from: body) else {
                throw UploadFailure.notHasoub
            }
            return value
        case 401: throw UploadFailure.wrongToken
        case 403: throw UploadFailure.refused
        // An older hasoub sends an unknown address to its sign-in page; a redirect is never followed.
        case 300...399, 405: throw UploadFailure.serverTooOld
        case 404: throw step == "begin" ? UploadFailure.serverTooOld : .dropped
        case 409 where step == "begin": throw UploadFailure.tooManyWaiting
        // 400 after a good begin is "too many messages"; 413 is more than 64 MB of text in all.
        case 400 where step == "part", 413: throw UploadFailure.tooLarge
        case 429: throw UploadFailure.tooManyTries
        default: throw UploadFailure.server(answer.0)
        }
    }
}
