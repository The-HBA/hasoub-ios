import SwiftUI
import HasoubCore

/// Step 1: the phone's chats, read once by the Shortcut, to tick the ones to export.
struct ChatPickerView: View {
    @Binding var chosen: [String]
    /// Told to the flow, which keeps the screen on.
    @Binding var isScanning: Bool
    let next: () -> Void

    /// Set once the Shortcut has answered: its setup then moves out of the way.
    @AppStorage("shortcutWorked") private var shortcutWorked = false

    @State private var list = ChatList.Content()
    @State private var search = ""
    @State private var typed = ""
    @State private var scanStarted: Date?
    @State private var problem: String?

    private var scanning: Bool { list.waiting(now: Date()) }

    /// Chosen names stay visible even when they are not in the scanned list.
    private var names: [String] {
        let all = chosen.filter { !ChatNames.matches($0, list.names) } + list.names
        return search.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            if !shortcutWorked {
                Section {
                    NavigationLink("Set up the Shortcut") { ShortcutView() }
                } footer: {
                    Text("First time? Only the Shortcuts app can read messages, so build its Shortcut once. Then scan your chats.")
                }
            }

            Section {
                if !list.names.isEmpty || scanning {
                    Button {
                        scan()
                    } label: {
                        HStack {
                            Text(scanning ? "Scanning..." : "Scan again")
                            if scanning { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(scanning)
                }
                if scanning { Button("Stop scanning") { stop() } }
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            } header: {
                Text("Step 1 of 3")
            } footer: {
                if let at = list.scannedAt {
                    Text(list.names.isEmpty
                         ? "The scan returned no names. Check \"Save chat list\" in the Shortcut."
                         : "\(list.names.count) chats, scanned \(at.formatted(date: .abbreviated, time: .shortened)). The names stay on this iPhone.")
                }
            }

            Section("Chats") {
                ForEach(names, id: \.self) { name in
                    Button { toggle(name) } label: {
                        HStack {
                            Text(name).foregroundStyle(Color.primary)
                            Spacer()
                            if ChatNames.matches(name, chosen) { Image(systemName: "checkmark") }
                        }
                    }
                    .accessibilityAddTraits(ChatNames.matches(name, chosen) ? .isSelected : [])
                }
            }

            Section("Not in the list?") {
                TextField("Name exactly as in Messages", text: $typed)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("Add") {
                    let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !ChatNames.matches(name, chosen) { chosen.append(name) }
                    typed = ""
                }
                .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !list.names.isEmpty {
                Section {
                    Button("Delete the list of chats", role: .destructive) {
                        Task {
                            do { try await ChatList.shared.forget() } catch { problem = error.localizedDescription }
                            await load()
                        }
                    }
                }
            }

            if shortcutWorked {
                Section { NavigationLink("Set up the Shortcut") { ShortcutView() } }
            }
        }
        .searchable(text: $search, prompt: "Search chats")
        .stepBar(back: nil) {
            if list.names.isEmpty && chosen.isEmpty {
                Button { scan() } label: { Text(scanning ? "Scanning..." : "Scan chats").stepButton() }
                    .disabled(scanning)
            } else {
                Button(action: next) { Text("Next").stepButton() }
                    .disabled(chosen.isEmpty)
                    .opacity(chosen.isEmpty ? 0.4 : 1)
            }
        }
        .onChange(of: scanning, initial: true) { _, on in isScanning = on }
        .onDisappear { isScanning = false }
        .task {
            await load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard list.requestedAt != nil else { continue }
                await load()
                if list.requestedAt != nil && !scanning {
                    try? await ChatList.shared.cancelRequest()
                    await load()
                    problem = "The Shortcut did not answer. Turn on its automation, then scan again."
                    continue
                }
                if scanning, let scanStarted, Date().timeIntervalSince(scanStarted) > 45 {
                    problem = "No answer from the Shortcut yet. Is its automation on? You can also run the Shortcut once by hand now."
                } else if !scanning {
                    problem = nil
                }
            }
        }
    }

    private func toggle(_ name: String) {
        if ChatNames.matches(name, chosen) {
            chosen.removeAll { ChatNames.matches($0, [name]) }
        } else {
            chosen.append(name)
        }
    }

    private func scan() {
        Task {
            do {
                try await PageSignal.requireAllowed()
                await PageSignal.clear()
                try await ChatList.shared.request(now: Date())
                scanStarted = Date()
                problem = nil
                try await PageSignal.send()
            } catch {
                problem = error.localizedDescription
            }
            await load()
        }
    }

    private func stop() {
        Task {
            await PageSignal.clear()
            try? await ChatList.shared.cancelRequest()
            problem = nil
            await load()
        }
    }

    private func load() async {
        do {
            list = try await ChatList.shared.content()
            if scanning && scanStarted == nil { scanStarted = list.requestedAt }
            let begun = (try? await ChatExport.shared.state())?.job?.begun == true
            if !list.names.isEmpty || begun { shortcutWorked = true }
        } catch { problem = error.localizedDescription }
    }
}
