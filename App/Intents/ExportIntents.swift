import AppIntents
import Foundation
import HasoubCore

// The chat export actions. None of them opens the app, shows a dialog or posts a notification.
// Inputs that may be empty are optional, so Shortcuts never stops to ask for them.

extension ChatExport {
    static let shared = ChatExport(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("chat-export", isDirectory: true))
}

/// Shortcuts shows an intent error's text only for this protocol.
struct ExportIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }

    static func wrap<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let failure as ChatSelection.Failure {
            throw ExportIntentError(message: failure.localizedDescription)
        } catch {
            throw ExportIntentError(message: "hasoub cannot use its export file: \(error.localizedDescription) Unlock the phone and run again.")
        }
    }
}

struct NewChatExportIntent: AppIntent {
    static var title: LocalizedStringResource = "New chat export"
    static var description = IntentDescription("Deletes the previous chat export and starts an empty one.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        try await ExportIntentError.wrap { try await ChatExport.shared.start() }
        return .result()
    }
}

struct ChatPositionsIntent: AppIntent {
    static var title: LocalizedStringResource = "Chat positions to open"
    static var description = IntentDescription("From one page's chat names, returns the positions of the messages from the wanted senders.")
    static var openAppWhenRun = false

    @Parameter(title: "Chat names")
    var names: [String]?

    @Parameter(title: "Wanted senders")
    var wanted: String

    @Parameter(title: "Messages in page")
    var count: Int

    @Parameter(title: "Last date of page")
    var pageEnd: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Positions of \(\.$wanted) among \(\.$names)") {
            \.$count
            \.$pageEnd
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[Int]> {
        let result = try await ExportIntentError.wrap {
            try await ChatExport.shared.select(names: names ?? [], wanted: wanted, count: count, pageEnd: pageEnd)
        }
        return .result(value: result.positions)
    }
}

struct AddExportMessageIntent: AppIntent {
    static var title: LocalizedStringResource = "Add message to chat export"
    static var description = IntentDescription("Adds one message to the chat export on this iPhone. Nothing is sent anywhere.")
    static var openAppWhenRun = false

    @Parameter(title: "Date")
    var date: Date?

    @Parameter(title: "Chat name")
    var chat: String?

    @Parameter(title: "Text")
    var text: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) from \(\.$chat) to the chat export") {
            \.$date
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let date else { return .result(value: "no date, skipped") }
        let outcome = try await ExportIntentError.wrap {
            try await ChatExport.shared.add(ExportMessage(date: date, chat: chat ?? "", text: text ?? ""))
        }
        return .result(value: outcome == .added ? "added" : "other chat, skipped")
    }
}

struct ChatExportFileIntent: AppIntent {
    static var title: LocalizedStringResource = "Get chat export file"
    static var description = IntentDescription("Returns chat-export.txt, oldest message first.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let built = try await ExportIntentError.wrap { try await ChatExport.shared.buildFile() }
        return .result(value: IntentFile(fileURL: built.url, filename: ChatExport.fileName, type: .plainText))
    }
}
