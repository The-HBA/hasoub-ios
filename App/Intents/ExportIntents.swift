import AppIntents
import Foundation
import HasoubCore
import UserNotifications

// The chat export actions. One Shortcut run reads one page; "Finish import page" posts a silent
// notification, and the Shortcut's automation starts the next run from it. In one run that reads
// several pages iOS asks for permission again for every page.

extension ChatExport {
    static let shared = ChatExport(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("chat-export", isDirectory: true))
}

/// The notifications that start the Shortcut.
enum PageSignal {
    private static let prefix = "import-page-"

    static func allowed() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
    }

    /// `after`: one second lets the current run end first; the long one restarts a broken run.
    static func send(after seconds: TimeInterval = 1) async throws {
        let content = UNMutableNotificationContent()
        content.title = "hasoub import"
        content.body = "Next page"
        content.interruptionLevel = .passive
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: prefix + UUID().uuidString, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)))
    }

    static func tell(_ text: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = "hasoub export"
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
        let now = Date()
        let begun = try await ExportIntentError.wrap {
            try await ChatExport.shared.withJob { job -> (page: Int, running: Bool, stopped: Bool) in
                let before = job.running
                let page = job.beginPage(now: now)
                return (page, job.running, before && !job.running)
            }
        }
        await PageSignal.clear()
        // If this run breaks, start the page again in ten minutes.
        if begun?.running == true { try? await PageSignal.send(after: 600) }
        if begun?.stopped == true { try? await PageSignal.tell("The export stopped. Open hasoub.") }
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

struct ImportSendersIntent: AppIntent {
    static var title: LocalizedStringResource = "Import senders"
    static var description = IntentDescription("Returns the chosen senders as a pattern for Match Text.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let wanted = try await ExportIntentError.wrap { try await ChatExport.shared.state().job?.wanted ?? [] }
        return .result(value: Senders.pattern(wanted))
    }
}

struct MessagesToReadIntent: AppIntent {
    static var title: LocalizedStringResource = "Messages to read"
    static var description = IntentDescription("From the number of found messages, returns the positions to open.")
    static var openAppWhenRun = false

    @Parameter(title: "Count")
    var count: Int

    @Parameter(title: "Page")
    var page: Int

    static var parameterSummary: some ParameterSummary { Summary("Messages to read of \(\.$count) in page \(\.$page)") }

    func perform() async throws -> some IntentResult & ReturnsValue<[Int]> {
        let count = count, page = page, now = Date()
        let positions = try await ExportIntentError.wrap {
            try await ChatExport.shared.withJob { $0.positions(page: page, count: count, now: now) }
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
        let page = page
        let next = try await ExportIntentError.wrap { try await ChatExport.shared.withJob { $0.finishPage(page) } }
        switch next {
        case .page?:
            await PageSignal.clear()
            try await PageSignal.send()
        case .done?:
            await PageSignal.clear()
            try? await PageSignal.tell("The export is ready.")
        case .failed?:
            await PageSignal.clear()
            try? await PageSignal.tell("The export stopped. Open hasoub.")
        case .nothing?, nil:
            break
        }
        return .result()
    }
}
