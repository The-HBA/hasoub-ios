import SwiftUI
import HasoubCore

/// The Shortcut and automation steps, shown inside the app.
struct GuideView: View {
    @Environment(\.dismiss) private var dismiss

    private let steps: [(String, String)] = [
        ("1. Pair", "Pair this app with hasoub (Settings > Phone setup > Show pairing code)."),
        ("2. Make a Shortcut", "In Shortcuts make a new shortcut named \"hasoub capture\" with these actions:\n- hasoub last sent date\n- Find Messages where Date Received is after the result, and Sender is your bank (one filter per bank sender)\n- Repeat with each: Send to hasoub (Message text: Repeat Item's Body, Sender: Repeat Item's Sender, Date: Repeat Item's Date Received)\n- Send waiting messages"),
        ("3. Run it automatically", "In Shortcuts > Automation add \"Message\": when a message contains a word your bank always uses, run \"hasoub capture\", Run Immediately. Add a second automation \"Time of Day\" a few times a day as a safety net."),
        ("4. If Find Messages gives nothing", "Use the Message automation's own input instead: Send to hasoub with the Shortcut Input's content and sender, then Send waiting messages."),
        ("5. Every 7 days", "A free Apple ID signs apps for 7 days. Keep SideStore's background refresh on, or open SideStore and refresh before the app expires. The App section shows the days left."),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink("Shortcut for the chat export") { ShortcutView() }
                }
                ForEach(steps, id: \.0) { step in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(step.0).font(.headline)
                        Text(step.1).font(.callout)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Shortcut setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// The chat export's Shortcut, built once by hand.
struct ShortcutView: View {
    var body: some View {
        List {
            Section("The Shortcut") {
                ForEach(Array(ShortcutGuide.steps.enumerated()), id: \.offset) { index, step in
                    Text("\(index + 1). \(step)").font(.callout)
                }
            }
            Section("The automation") { Text(ShortcutGuide.trigger).font(.callout) }
        }
        .navigationTitle("Export Shortcut")
        .navigationBarTitleDisplayMode(.inline)
    }
}
