import AppIntents
import Foundation
import HasoubCore

/// "Send to hasoub": adds one message to the waiting queue. It never touches the network, so it is
/// fast inside a Repeat over many messages and safe offline. Lives in the main app (no extension),
/// so no App Group is needed under a free Apple ID.
struct SendToHasoubIntent: AppIntent {
    static var title: LocalizedStringResource = "Send to hasoub"
    static var description = IntentDescription("Adds one bank message to hasoub's waiting queue. Run \"Send waiting messages\" afterwards to deliver them.")
    static var openAppWhenRun = false

    @Parameter(title: "Message text")
    var text: String

    @Parameter(title: "Sender", default: "")
    var sender: String

    @Parameter(title: "Date")
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Send \(\.$text) from \(\.$sender) to hasoub") {
            \.$date
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let result = try CaptureStore.shared.capture(sender: sender, body: text, date: date)
        return .result(value: CaptureStore.describe(result))
    }
}

/// "Send waiting messages": delivers the queue to hasoub in batches.
struct SendWaitingMessagesIntent: AppIntent {
    static var title: LocalizedStringResource = "Send waiting messages"
    static var description = IntentDescription("Sends every waiting message to your hasoub. Messages stay waiting if hasoub cannot be reached.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let summary = await CaptureStore.shared.sendWaiting()
        return .result(value: summary)
    }
}

/// "hasoub last sent date": the newest message date already delivered, minus a one-hour overlap,
/// so a Shortcut's Find Messages can ask only for newer messages. Without history: 3 days ago.
struct LastSentDateIntent: AppIntent {
    static var title: LocalizedStringResource = "hasoub last sent date"
    static var description = IntentDescription("The date to search messages from: the newest message already sent, minus one hour.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Date> {
        CaptureStore.shared.reload()
        let fallback = Date().addingTimeInterval(-3 * 86_400)
        guard let iso = CaptureStore.shared.file.queue.lastSentMessageDate,
              let last = ISO8601DateFormatter().date(from: iso) else {
            return .result(value: fallback)
        }
        return .result(value: last.addingTimeInterval(-3_600))
    }
}

struct HasoubShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SendWaitingMessagesIntent(),
                    phrases: ["Send waiting messages to \(.applicationName)"],
                    shortTitle: "Send waiting messages",
                    systemImageName: "paperplane")
        AppShortcut(intent: LastSentDateIntent(),
                    phrases: ["\(.applicationName) last sent date"],
                    shortTitle: "Last sent date",
                    systemImageName: "clock")
    }
}
