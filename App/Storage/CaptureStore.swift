import Foundation
import HasoubCore

/// One entry in the "what the app received" list (the spike's record of what Shortcuts hands over).
struct ReceivedEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var at: Date
    var sender: String
    var body: String
    var date: String?
    var result: String
}

/// Everything the app keeps on disk, in one file.
struct StoreFile: Codable {
    var queue = CaptureQueue()
    var received: [ReceivedEntry] = []
    var lastResult: String?
    var lastResultAt: Date?
    var lastCaptureAt: Date?
    /// The last result again, to show in the app's language.
    var lastNote: SendNote?

    init() {}

    // Every field is optional on reading, so a file written by an older build still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        queue = try c.decode(CaptureQueue.self, forKey: .queue)
        received = (try? c.decodeIfPresent([ReceivedEntry].self, forKey: .received)) ?? []
        lastResult = try? c.decodeIfPresent(String.self, forKey: .lastResult)
        lastResultAt = try? c.decodeIfPresent(Date.self, forKey: .lastResultAt)
        lastCaptureAt = try? c.decodeIfPresent(Date.self, forKey: .lastCaptureAt)
        lastNote = try? c.decodeIfPresent(SendNote.self, forKey: .lastNote)
    }
}

/// The app's state. Intents and screens both go through `CaptureStore.shared`, on the main actor.
/// The file is protected "until first user authentication", so automations can read and write it
/// while the phone is locked; the token lives in the Keychain, never in this file.
@MainActor
final class CaptureStore: ObservableObject {
    static let shared = CaptureStore()
    static let receivedLimit = 50

    @Published private(set) var file = StoreFile()
    @Published private(set) var pairing: Pairing?
    @Published private(set) var sending = false
    /// False when the store file exists but could not be read (phone not yet unlocked after a
    /// restart, or a damaged file). Nothing is saved then, so the queue on disk is never replaced.
    @Published private(set) var loaded = true

    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("hasoub-store.json")
    }()

    private init() { reload() }

    func reload() {
        if !Demo.active { pairing = PairingKeychain.load() }
        guard FileManager.default.fileExists(atPath: url.path) else {
            loaded = true          // first run: an empty store is the truth
            return
        }
        do {
            let data = try Data(contentsOf: url)
            file = try JSONDecoder().decode(StoreFile.self, from: data)
            loaded = true
        } catch let error as DecodingError {
            // A damaged or unknown file: keep a copy, then start fresh rather than lose captures.
            _ = error
            let backup = url.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: url, to: backup)
            file = StoreFile()
            loaded = true
        } catch {
            loaded = false         // locked (data protection) or another read error: retry later
        }
    }

    @discardableResult
    private func save() -> Bool {
        guard loaded, let data = try? JSONEncoder().encode(file) else { return false }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var u = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true      // bank messages never go to iCloud or computer backups
            try? u.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }

    #if DEBUG
    /// For the build's pictures only: shown, never saved.
    func demo(_ pairing: Pairing) { self.pairing = pairing }
    #endif

    // MARK: pairing

    func pair(with text: String) throws {
        let p = try PairingParser.parse(text)
        guard PairingKeychain.save(p) else { throw StoreError.keychain }
        pairing = p
    }

    func unpair() {
        PairingKeychain.delete()
        pairing = nil
    }

    // MARK: capture

    /// Adds one message to the queue. Fast and safe offline; nothing is sent here.
    func capture(sender: String, body: String, date: Date?) throws -> AddResult {
        reload()
        guard loaded else { throw StoreError.unavailable }
        let iso = date.map { ISO8601DateFormatter().string(from: $0) }
        let msg = CapturedMessage(sender: sender.trimmingCharacters(in: .whitespacesAndNewlines),
                                  body: body, date: iso, capturedAt: Date())
        var queue = file.queue
        queue.prune(now: Date())
        let result = queue.add(msg)
        file.queue = queue
        file.lastCaptureAt = Date()
        file.received.insert(ReceivedEntry(at: Date(), sender: msg.sender, body: body, date: iso,
                                           result: Self.describe(result)), at: 0)
        if file.received.count > Self.receivedLimit { file.received.removeLast(file.received.count - Self.receivedLimit) }
        guard save() else { throw StoreError.unavailable }
        return result
    }

    static func describe(_ r: AddResult) -> String {
        switch r {
        case .queued: return K("waiting to send")
        case .alreadyQueued: return K("already waiting")
        case .alreadySent: return K("already sent")
        case .empty: return K("empty, skipped")
        }
    }

    // MARK: sending

    /// Sends every waiting message, one batch at a time. Returns a one-line summary.
    func sendWaiting() async -> String {
        if sending { return "Already sending." }
        reload()
        guard loaded else { return "The phone is still locked since it restarted: unlock it once, then run again." }
        guard let pairing else { return record(.notPaired) }
        if file.queue.waiting.isEmpty { return record(.nothingWaiting) }
        sending = true
        defer { sending = false }
        var storedTotal = 0, invalidTotal = 0, batches = 0
        // Shortcuts stops an intent after about 30 seconds; leave the rest for the next run.
        let deadline = Date().addingTimeInterval(20)
        while !file.queue.waiting.isEmpty {
            if batches > 0 && Date() > deadline {
                return record(.soFar(stored: storedTotal, waiting: file.queue.waiting.count))
            }
            let batch = file.queue.nextBatch()
            let outcome = await Sender.send(pairing: pairing, batch: batch)
            switch outcome {
            case .delivered(let stored, let invalid):
                var q = file.queue
                q.markDelivered(batch, at: Date())
                file.queue = q
                save()
                storedTotal += stored; invalidTotal += invalid; batches += 1
            case .retry(let reason):
                return record(.failed(storedBefore: batches > 0 ? storedTotal : nil, reason: reason,
                                     waiting: file.queue.waiting.count))
            }
        }
        return record(.sent(stored: storedTotal, invalid: invalidTotal))
    }

    /// Keeps the result and returns it in English, as the Shortcut action always has.
    private func record(_ note: SendNote) -> String {
        file.lastResult = note.english
        file.lastNote = note
        file.lastResultAt = Date()
        save()
        return note.english
    }

    /// The last result in the app's language.
    var lastResultText: String? {
        guard let note = file.lastNote else { return file.lastResult }
        switch note {
        case .notPaired: return T("Not paired: open Hasoub and pair first.")
        case .nothingWaiting: return T("Nothing waiting.")
        case .soFar(let stored, let waiting):
            return T("Sent %@ so far.", String(stored)) + " " + T("%@ still waiting for the next run.", String(waiting))
        case .failed(let before, let reason, let waiting):
            let found = IngestOutcome.translatable(reason)
            let why = found.values.first.map { T(found.key, $0) } ?? T(found.key)
            let sentPart = before.map { T("Sent %@ before the error.", String($0)) + " " } ?? ""
            return sentPart + why + " " + T("%@ still waiting.", String(waiting))
        case .sent(let stored, let invalid):
            let refused = invalid > 0 ? " " + T("%@ refused as invalid.", String(invalid)) : ""
            return T("Sent: Hasoub stored %@.", String(stored)) + refused
        }
    }

    func clearReceivedList() {
        file.received.removeAll()
        save()
    }

    func clearWaiting() {
        var q = file.queue
        q.clearWaiting()
        file.queue = q
        save()
    }
}

enum StoreError: Error, CustomStringConvertible, LocalizedError {
    case keychain
    case unavailable

    var description: String {
        switch self {
        case .keychain: return "The pairing could not be saved in the Keychain."
        case .unavailable: return "hasoub cannot read its queue yet: unlock the phone once after a restart, then run again. Nothing was lost."
        }
    }
    var errorDescription: String? { description }
}
