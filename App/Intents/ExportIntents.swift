import AppIntents
import Foundation
import HasoubCore
import UIKit
import UserNotifications

// The chat export actions. A locked phone may answer Find Message with nothing, so no run counts
// while the phone's protected data is closed. One Shortcut run reads one page; "Finish import page" posts a silent
// notification, and the Shortcut's automation starts the next run from it. In one run that reads
// several pages iOS asks for permission again for every page.

extension ChatExport {
    static let shared = ChatExport(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("chat-export", isDirectory: true))
}

extension ChatList {
    static let shared = ChatList(file: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("chat-list.json"))
}

/// What a locked phone does to a running export. The decisions are in ImportJob.
enum ExportLock {
    static func isLocked() async -> Bool {
        await MainActor.run { !UIApplication.shared.isProtectedDataAvailable }
    }

    static func locked() async {
        let now = Date()
        _ = try? await ChatExport.shared.withJob { $0.noteLock(now: now) }
        await retryLater()
    }

    static func unlocked() async {
        _ = try? await ChatExport.shared.withJob { $0.noteUnlock() }
        guard let job = try? await ChatExport.shared.state().job, job.running, job.held else { return }
        await PageSignal.clear()
        try? await PageSignal.send()
    }

    /// Whether the unlock starts anything by itself is unknown, so ask again at growing intervals.
    /// Returns false when nothing is held.
    @discardableResult
    static func retryLater() async -> Bool {
        guard let job = try? await ChatExport.shared.state().job, job.running, job.held else { return false }
        await PageSignal.clear()
        if await isLocked() || job.lockIsFresh(now: Date()) {
            for delay in job.retryDelays { try? await PageSignal.send(after: delay) }
        } else {
            try? await PageSignal.send()
        }
        return true
    }
}

/// The notifications that start the Shortcut.
enum PageSignal {
    private static let prefix = "import-page-"

    struct NotAllowed: LocalizedError {
        var errorDescription: String? { T("Allow notifications for Hasoub in iOS Settings. They start the Shortcut.") }
    }

    static func requireAllowed() async throws {
        guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) else { throw NotAllowed() }
    }

    /// `after`: one second lets the current run end first; the long one restarts a broken run.
    static func send(after seconds: TimeInterval = 1) async throws {
        let content = UNMutableNotificationContent()
        // The automation looks for this title: not translated.
        content.title = PageNotification.title
        content.body = T("Reading goes on")
        content.interruptionLevel = .passive
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: prefix + UUID().uuidString, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)))
    }

    static func tell(_ text: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = T("Hasoub export")
        content.body = text
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "import-news", content: content, trigger: nil))
    }

    /// Removes waiting restarts and the used page notifications.
    static func clear() async {
        let center = UNUserNotificationCenter.current()
        let waiting = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: waiting)
        let shown = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(prefix) }
        center.removeDeliveredNotifications(withIdentifiers: shown)
    }
}

/// Shortcuts shows an intent error's text only for this protocol.
struct ExportIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }

    static func wrap<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch {
            throw ExportIntentError(message: "hasoub cannot use its export file: \(error.localizedDescription) Unlock the phone and run again.")
        }
    }
}

struct BeginImportPageIntent: AppIntent {
    static var title: LocalizedStringResource = "Begin import page"
    static var description = IntentDescription("Begins one page of the chat export and returns its number.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        let now = Date(), locked = await ExportLock.isLocked()
        let begun = try await ExportIntentError.wrap {
            try await ChatExport.shared.withJob { job -> (page: Int, running: Bool, stopped: Bool, wait: TimeInterval) in
                let before = job.running
                let page = job.beginPage(now: now, locked: locked)
                return (page, job.running, before && !job.running, job.waitBeforeNext(now: now))
            }
        }
        if await ExportLock.retryLater() { return .result(value: 0) }
        await PageSignal.clear()
        // If this run breaks, start the page again in ten minutes.
        // Refused because the second read of the last dates came too early: ask again when it may run.
        if let begun, begun.running {
            try? await PageSignal.send(after: begun.page == 0 && begun.wait > 1 ? begun.wait : 600)
        }
        if begun?.stopped == true { try? await PageSignal.tell(T("The export stopped. Open Hasoub.")) }
        return .result(value: begun?.page ?? 0)
    }
}

struct ImportFromDateIntent: AppIntent {
    static var title: LocalizedStringResource = "Import from date"
    static var description = IntentDescription("Returns the date to search after.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<Date> {
        let now = Date()
        let job = try await ExportIntentError.wrap { try await ChatExport.shared.state().job }
        return .result(value: job?.pageStart(now: now) ?? now.addingTimeInterval(86_400))
    }
}

struct ImportToDateIntent: AppIntent {
    static var title: LocalizedStringResource = "Import to date"
    static var description = IntentDescription("Returns the date to search before.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<Date> {
        let now = Date()
        let job = try await ExportIntentError.wrap { try await ChatExport.shared.state().job }
        return .result(value: job?.pageEnd(now: now) ?? now.addingTimeInterval(86_401))
    }
}

struct ImportTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Import task"
    static var description = IntentDescription("Returns what this run has to do: chats (list the chats) or messages.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let now = Date()
        return .result(value: try await ExportIntentError.wrap { try await ChatList.shared.task(now: now) })
    }
}

struct SaveChatListIntent: AppIntent {
    static var title: LocalizedStringResource = "Save chat list"
    static var description = IntentDescription("Keeps the names of your chats on this iPhone, to choose from in hasoub. Nothing is sent anywhere.")
    static var openAppWhenRun = false

    @Parameter(title: "Chat names")
    var names: [String]?

    static var parameterSummary: some ParameterSummary { Summary("Save chat list \(\.$names)") }

    func perform() async throws -> some IntentResult {
        // A locked phone may list no chats: keep the request open for the next run.
        if await ExportLock.isLocked() { return .result() }
        let names = names ?? [], now = Date()
        try await ExportIntentError.wrap { try await ChatList.shared.receive(names, now: now) }
        await PageSignal.clear()
        return .result()
    }
}

struct MessagesToReadIntent: AppIntent {
    static var title: LocalizedStringResource = "Messages to read"
    static var description = IntentDescription("From one page's chat names, returns the positions of the chosen chats' messages.")
    static var openAppWhenRun = false

    @Parameter(title: "Count")
    var count: Int

    @Parameter(title: "Page")
    var page: Int

    @Parameter(title: "Chat names")
    var names: [String]?

    static var parameterSummary: some ParameterSummary {
        Summary("Messages to read of \(\.$count) in page \(\.$page) from \(\.$names)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[Int]> {
        let count = count, page = page, names = names ?? [], now = Date()
        let locked = await ExportLock.isLocked()
        let positions = try await ExportIntentError.wrap {
            try await ChatExport.shared.withJob { $0.positions(page: page, count: count, names: names, now: now, locked: locked) }
        }
        return .result(value: positions ?? [])
    }
}

struct SaveImportMessageIntent: AppIntent {
    static var title: LocalizedStringResource = "Save import message"
    static var description = IntentDescription("Adds one message to the chat export on this iPhone. Nothing is sent anywhere.")
    static var openAppWhenRun = false

    @Parameter(title: "Message")
    var message: String

    static var parameterSummary: some ParameterSummary { Summary("Save import message \(\.$message)") }

    func perform() async throws -> some IntentResult {
        let message = message
        _ = try await ExportIntentError.wrap { try await ChatExport.shared.add(handedOver: message) }
        return .result()
    }
}

struct FinishImportPageIntent: AppIntent {
    static var title: LocalizedStringResource = "Finish import page"
    static var description = IntentDescription("Ends the page and starts the next one with a silent notification.")
    static var openAppWhenRun = false

    @Parameter(title: "Page")
    var page: Int

    static var parameterSummary: some ParameterSummary { Summary("Finish import page \(\.$page)") }

    func perform() async throws -> some IntentResult {
        let page = page, now = Date(), locked = await ExportLock.isLocked()
        let next = try await ExportIntentError.wrap {
            try await ChatExport.shared.withJob { $0.finishPage(page, now: now, locked: locked) }
        }
        switch next {
        case .page?:
            await PageSignal.clear()
            let job = try? await ChatExport.shared.state().job
            try await PageSignal.send(after: job?.waitBeforeNext(now: Date()) ?? 1)
        case .done?:
            await PageSignal.clear()
            try? await PageSignal.tell(T("The export is ready."))
        case .failed?:
            await PageSignal.clear()
            try? await PageSignal.tell(T("The export stopped. Open Hasoub."))
        case .held?:
            await ExportLock.retryLater()
        case .nothing?, nil:
            break
        }
        return .result()
    }
}
