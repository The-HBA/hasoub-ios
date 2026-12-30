import Foundation

/// The text of the chat export Shortcut's instructions, shown in the app and repeated in README.md.
public enum ShortcutGuide {
    public static let before: [String] = [
        "Settings > Apps > Shortcuts > Advanced: turn on \"Allow Sharing Large Amounts of Data\". Without it iOS may stop or ask when 500 chat names are handed to hasoub.",
        "The first run asks for permission to read Messages and to share with hasoub. Choose Always Allow.",
        "Keep the phone unlocked and charging during a long export.",
    ]

    public static let steps: [String] = [
        "New chat export (hasoub).",
        "Ask for Input, type Text: \"Sender names, separate several with |\". Set Variable \"wanted\".",
        "Ask for Input, type Date: \"Export from which date?\". Set Variable \"cursor\".",
        "Repeat 500 times. Steps 5 to 11 are inside it.",
        "Find Messages: ONE filter, Date is after \"cursor\". Sort by Date, Oldest First. Limit on, 500. No sender or content filter.",
        "Count Items in the found Messages.",
        "Get Item from List: Last Item of the found Messages.",
        "Chat positions to open (hasoub): Chat names = the found Messages, then tap it and choose Conversation; Wanted senders = \"wanted\"; Messages in page = the Count; Last date of page = the Date of the last item.",
        "Repeat with Each of the positions. Inside: Get Item from List, Item at Index = Repeat Item, from the found Messages; then Add message to chat export (hasoub): Date = its Date, Chat name = its Conversation, Text = its Content. End this Repeat.",
        "If Count is less than 500: Stop This Shortcut. End If. (An empty page stops here too.)",
        "Adjust Date: subtract 1 second from the Date of the last item. Set Variable \"cursor\" to the result.",
        "End the Repeat 500 times.",
    ]

    public static let after = "Open hasoub > Chat export to see the count and dates, and to share chat-export.txt. Add no notification, alert or Show Result action."

    public static let prompt = """
    Create a shortcut named "Export Chat Fast". Use exactly these actions in this order.

    1. The action "New chat export" from the app hasoub.
    2. Ask for Input, type Text, with the prompt "Sender names, separate several with |". Set variable "wanted" to the answer.
    3. Ask for Input, type Date, with the prompt "Export from which date?". Set variable "cursor" to the answer.
    4. Repeat 500 times. Steps 5 to 11 are inside this repeat.
    5. Find Messages with ONLY ONE filter: Date is after the variable "cursor". Sort by Date, order Oldest First. Turn Limit ON and get 500 items. Do NOT add a filter for sender, contact, conversation or content.
    6. Count the items found in step 5.
    7. Get Item from List: Last Item of the messages found in step 5.
    8. The hasoub action "Chat positions to open": Chat names is the Conversation property of the messages found in step 5 (the whole list, not one item); Wanted senders is the variable "wanted"; Messages in page is the count from step 6; Last date of page is the Date property of the item from step 7.
    9. Repeat with each item in the result of step 8. Inside this inner repeat: Get Item from List, Item at Index, using the inner Repeat Item as the index, from the messages found in step 5. Then the hasoub action "Add message to chat export": Date is that item's Date, Chat name is that item's Conversation, Text is that item's Content. End the inner repeat.
    10. If the count from step 6 is less than 500, Stop This Shortcut. End the If.
    11. Adjust Date: subtract 1 second from the Date property of the item from step 7. Set variable "cursor" to the result. Then end the Repeat 500 times.

    Rules: do not add any notification, alert, Show Result or Quick Look action. Do not use any AI model. Do not send, delete or mark any message as read. Do not use Get Contents of URL.
    """
}
