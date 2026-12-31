import SwiftUI
import HasoubCore

/// Step 1: the phone's chats, read once by the Shortcut, to tick the ones to export.
struct ChatPickerView: View {
    @Binding var chosen: [String]
    /// Told to the flow, which keeps the screen on.
    @Binding var isScanning: Bool
    let back: () -> Void
    let next: () -> Void

    /// Set once the Shortcut has answered: its setup then moves out of the way.
    @AppStorage("shortcutWorked") private var shortcutWorked = false

    @State private var list = ChatList.Content()
    @State private var counts: [String: Int] = [:]
    @State private var showShortcut = false
    @State private var search = ""
    @State private var typed = ""
    @State private var scanStarted: Date?
    @State private var problem: String?

    private var scanning: Bool { list.waiting(now: Date()) }

    /// Most messages first, as far as earlier exports know. Chosen names stay even when not in the scanned list.
    private var names: [String] {
        let all = ChatNames.sorted(chosen.filter { !ChatNames.matches($0, list.names) } + list.names, by: counts)
        return search.isEmpty ? all : all.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        Screen(title: T("Choose chats"), back: back) {
            if !shortcutWorked {
                Panel {
                    Note(T("First time? Only the Shortcuts app can read messages, so build its Shortcut once. Then scan your chats."))
                    Button(T("Set up the Shortcut")) { showShortcut = true }.buttonStyle(RetroButton())
                }
            }

            Panel(title: T("Step 1 of 3")) {
                if let at = list.scannedAt {
                    Note(list.names.isEmpty
                         ? T("The scan returned no names. Check \"Save chat list\" in the Shortcut.")
                         : T("Chats: %@, scanned %@. The names stay on this iPhone.", String(list.names.count), Language.moment(at)),
                         colour: Look.ink2)
                }
                if !list.names.isEmpty || scanning {
                    Button(scanning ? T("Scanning...") : T("Scan again")) { scan() }
                        .buttonStyle(RetroButton())
                        .disabled(scanning)
                }
                if scanning { Button(T("Stop scanning")) { stop() }.buttonStyle(RetroButton()) }
                if let problem { Warning(problem) }
            }

            if !names.isEmpty || !search.isEmpty {
                Panel(title: T("Chats")) {
                    TextField(T("Search chats"), text: $search)
                        .autocorrectionDisabled()
                        .modifier(RetroField())
                    LazyVStack(spacing: 0) {
                        ForEach(names, id: \.self) { name in
                            CheckRow(text: name, detail: ChatNames.count(of: name, in: counts).map(String.init),
                                     on: ChatNames.matches(name, chosen)) { toggle(name) }
                        }
                    }
                    .padding(.horizontal, 8)
                    .background(Look.row)
                    if !counts.isEmpty {
                        Note(T("The numbers are messages from your earlier exports."), colour: Look.ink2)
                    }
                }
            }

            Panel(title: T("Not in the list?")) {
                TextField(T("Name exactly as in Messages"), text: $typed)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .modifier(RetroField())
                Button(T("Add")) {
                    let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !ChatNames.matches(name, chosen) { chosen.append(name) }
                    typed = ""
                }
                .buttonStyle(RetroButton())
                .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !list.names.isEmpty {
                Button(T("Delete the list of chats")) {
                    Task {
                        do { try await ChatList.shared.forget() } catch { problem = error.localizedDescription }
                        await load()
                    }
                }
                .buttonStyle(RetroButton(danger: true))
            }

            if shortcutWorked {
                Button(T("Set up the Shortcut")) { showShortcut = true }.buttonStyle(RetroButton())
            }
        } footer: {
            if list.names.isEmpty && chosen.isEmpty {
                Button(scanning ? T("Scanning...") : T("Scan chats")) { scan() }
                    .buttonStyle(RetroButton(primary: true))
                    .disabled(scanning)
            } else {
                Button(T("Next"), action: next)
                    .buttonStyle(RetroButton(primary: true))
                    .disabled(chosen.isEmpty)
            }
        }
        .sheet(isPresented: $showShortcut) { ShortcutView() }
        .onChange(of: scanning, initial: true) { _, on in isScanning = on }
        .onDisappear { isScanning = false }
        .task {
            counts = ChatNames.counts(await ChatExport.shared.list())
            await load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard list.requestedAt != nil else { continue }
                await load()
                if list.requestedAt != nil && !scanning {
                    try? await ChatList.shared.cancelRequest()
                    await load()
                    problem = T("The Shortcut did not answer. Turn on its automation, then scan again.")
                    continue
                }
                if scanning, let scanStarted, Date().timeIntervalSince(scanStarted) > 45 {
                    problem = T("No answer from the Shortcut yet. Is its automation on? You can also run the Shortcut once by hand now.")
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
