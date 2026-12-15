import Foundation

/// One SMS as the phone captured it.
public struct CapturedMessage: Codable, Equatable, Identifiable, Sendable {
    public var sender: String
    public var body: String
    /// The message date as ISO 8601, if the Shortcut gave one. hasoub uses it only as a fallback.
    public var date: String?
    public var capturedAt: Date
    /// The phone's "already sent" key (see `PhoneKey`).
    public var key: String

    public var id: String { key }

    public init(sender: String, body: String, date: String?, capturedAt: Date) {
        self.sender = sender
        self.body = body
        self.date = date
        self.capturedAt = capturedAt
        self.key = PhoneKey.make(sender: sender, body: body)
    }
}

/// The phone's own "already sent" key: SHA-256 of the exact sender, one 0x1F byte, and the exact
/// body, all UTF-8, as lower-case hex. Provisional until the P4.S5 phone contract fixes it.
/// hasoub keeps its own dedupe key (sender plus normalised body), so a resend is never booked twice.
public enum PhoneKey {
    public static func make(sender: String, body: String) -> String {
        SHA256.hex(Array(sender.utf8) + [0x1F] + Array(body.utf8))
    }
}

/// What happened when a message was added.
public enum AddResult: Equatable, Sendable {
    case queued
    case alreadyQueued
    case alreadySent
    case empty
}

/// The waiting messages plus the keys sent recently, kept as one value so it can be saved to a
/// single file and tested without a phone.
public struct CaptureQueue: Codable, Equatable, Sendable {
    public static let sentKeyDays: Double = 14
    public static let maxBatch = 200

    public private(set) var waiting: [CapturedMessage] = []
    /// key -> when it was delivered
    public private(set) var sent: [String: Date] = [:]
    /// The newest message date delivered (a high-water mark for Find Messages), if any.
    public private(set) var lastSentMessageDate: String?
    public private(set) var lastSendAt: Date?

    public init() {}

    @discardableResult
    public mutating func add(_ message: CapturedMessage) -> AddResult {
        if message.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .empty }
        if sent[message.key] != nil { return .alreadySent }
        if waiting.contains(where: { $0.key == message.key }) { return .alreadyQueued }
        waiting.append(message)
        return .queued
    }

    /// The next batch to send, oldest first.
    public func nextBatch() -> [CapturedMessage] {
        Array(waiting.prefix(Self.maxBatch))
    }

    /// Called after hasoub answered HTTP 200 for `batch`: every item is stored or can never be.
    public mutating func markDelivered(_ batch: [CapturedMessage], at now: Date) {
        let keys = Set(batch.map(\.key))
        waiting.removeAll { keys.contains($0.key) }
        for k in keys { sent[k] = now }
        let newest = batch.compactMap(\.date).max()
        if let newest, newest > (lastSentMessageDate ?? "") { lastSentMessageDate = newest }
        lastSendAt = now
        prune(now: now)
    }

    /// Forgets sent keys older than 14 days.
    public mutating func prune(now: Date) {
        let limit = now.addingTimeInterval(-Self.sentKeyDays * 86_400)
        sent = sent.filter { $0.value >= limit }
    }

    public mutating func clearWaiting() { waiting.removeAll() }
}
