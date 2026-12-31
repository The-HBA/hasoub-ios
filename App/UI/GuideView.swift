import SwiftUI
import HasoubCore

/// The Shortcut and automation steps, shown inside the app.
struct GuideView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showShortcut = false

    private let steps: [(String, String)] = [
        (T("1. Pair"), T("Pair this app with Hasoub (Settings > Phone setup > Show pairing code).")),
        (T("2. Make a Shortcut"), T("In Shortcuts make a new shortcut named \"hasoub capture\" with these actions:\n- hasoub last sent date\n- Find Messages where Date Received is after the result, and Sender is your bank (one filter per bank sender)\n- Repeat with each: Send to hasoub (Message text: Repeat Item's Body, Sender: Repeat Item's Sender, Date: Repeat Item's Date Received)\n- Send waiting messages")),
        (T("3. Run it automatically"), T("In Shortcuts > Automation add \"Message\": when a message contains a word your bank always uses, run \"hasoub capture\", Run Immediately. Add a second automation \"Time of Day\" a few times a day as a safety net.")),
        (T("4. If Find Messages gives nothing"), T("Use the Message automation's own input instead: Send to hasoub with the Shortcut Input's content and sender, then Send waiting messages.")),
        (T("5. Every 7 days"), T("A free Apple ID signs apps for 7 days. Keep SideStore's background refresh on, or open SideStore and refresh before the app expires. The App section shows the days left.")),
    ]

    var body: some View {
        Screen(title: T("Shortcut setup"), back: { dismiss() }) {
            Button(T("Shortcut for the chat export")) { showShortcut = true }.buttonStyle(RetroButton(primary: true))
            ForEach(steps, id: \.0) { step in
                Panel(title: step.0) { Note(step.1) }
            }
        }
        .sheet(isPresented: $showShortcut) { ShortcutView() }
    }
}

/// The chat export's Shortcut, built once by hand.
struct ShortcutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Screen(title: T("Export Shortcut"), back: { dismiss() }) {
            Panel(title: T("The Shortcut")) {
                ForEach(Array(ShortcutGuide.steps.enumerated()), id: \.offset) { index, step in
                    Note("\(index + 1). " + T(step))
                }
            }
            Panel(title: T("The automation")) { Note(T(ShortcutGuide.trigger)) }
        }
    }
}
