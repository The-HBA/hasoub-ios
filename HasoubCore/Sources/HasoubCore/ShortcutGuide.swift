import Foundation

/// The chat export Shortcut's instructions, shown in the app and repeated in README.md.
public enum ShortcutGuide {
    public static let steps: [String] = [
        "Begin import page (hasoub).",
        "Import from date (hasoub).",
        "Import to date (hasoub).",
        "Find Message, All are true: Date is after \"Import from date\"; Date is before \"Import to date\". Sort by Date, Oldest First. Limit on, 500.",
        "Count Items in Message.",
        "Import senders (hasoub).",
        "Messages to read (hasoub): Count, and Page = Begin import page.",
        "Repeat with each item in \"Messages to read\". Steps 9 to 15 are inside it.",
        "Get Item at Index \"Repeat Item\" from Message.",
        "Match \"Import senders\" in Item from List > Conversation.",
        "If Matches has any value. Steps 12 to 15 are inside it.",
        "Format Date: Item from List > Date. Date Format: ISO 8601, Include ISO 8601 Time on.",
        "Dictionary, three Text rows: chat = Item from List > Conversation; date = Formatted Date; body = Item from List > Body.",
        "Text: Dictionary.",
        "Save import message (hasoub): Text. Then End If, End Repeat.",
        "Finish import page (hasoub), after End Repeat: Page = Begin import page.",
    ]

    public static let trigger = "Then add the automation \"When I receive a notification from hasoub\", with no filter, running at once without asking. It starts the Shortcut again for every page. The app sends these notifications silently."
}
