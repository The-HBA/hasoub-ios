import Foundation

/// The chat export Shortcut's instructions, shown in the app and repeated in README.md.
public enum ShortcutGuide {
    public static let steps: [String] = [
        "Import task (hasoub).",
        "If \"Import task\" is chats. Steps 3 to 5 are inside it.",
        "Find Conversation, no filter. Sort by Date, Latest First. Limit on, 500.",
        "Save chat list (hasoub): Conversation > Display Name.",
        "Stop this shortcut. Then End If.",
        "Begin import page (hasoub).",
        "Import from date (hasoub).",
        "Import to date (hasoub).",
        "Find Message, All are true: Date is after \"Import from date\"; Date is before \"Import to date\". Sort by Date, Oldest First. Limit on, 500.",
        "Count Items in Message.",
        "Messages to read (hasoub): Count; Page = Begin import page; Chat names = Message > Conversation.",
        "Repeat with each item in \"Messages to read\". Steps 13 to 17 are inside it.",
        "Get Item at Index \"Repeat Item\" from Message.",
        "Format Date: Item from List > Date. Date Format: ISO 8601, Include ISO 8601 Time on.",
        "Dictionary, three Text rows: chat = Item from List > Conversation; date = Formatted Date; body = Item from List > Body.",
        "Text: Dictionary.",
        "Save import message (hasoub): Text. Then End Repeat.",
        "Finish import page (hasoub): Page = Begin import page.",
    ]

    public static let trigger = "Then add the automation \"When I receive a notification from hasoub\", with no filter, running at once without asking. It starts the Shortcut again for the next messages. The app sends these notifications silently."
}
