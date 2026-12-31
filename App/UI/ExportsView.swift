import SwiftUI
import HasoubCore

/// The exports this iPhone keeps.
struct ExportsView: View {
    @Binding var path: [Route]
    @State private var exports: [KeptExport]?

    var body: some View {
        Screen(title: T("My exports"), back: { if !path.isEmpty { path.removeLast() } }) {
            Note(T("The last %@ exports stay on this iPhone, and every unfinished one.", String(ChatExport.keptLimit)),
                 colour: Look.ink2)
            if let exports, !exports.isEmpty {
                Fact(T("Space used (MB)"), String(format: "%.1f", Double(exports.reduce(0) { $0 + $1.bytes }) / 1_000_000))
            }
            if exports?.isEmpty == true { Panel { Note(T("No export yet.")) } }
            ForEach(exports ?? []) { export in
                Button { path.append(.detail(export.id)) } label: { row(export) }
                    .buttonStyle(.plain)
            }
        }
        .onAppear { Task { exports = await ChatExport.shared.list() } }
    }

    private func row(_ export: KeptExport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Language.moment(export.date)).pixel(16, bold: true)
            if export.state == .unreadable {
                Note(T("Cannot be read"), colour: Look.neg)
            } else {
                Note(T("Messages: %@", String(export.count)))
                Note(export.chats.map(\.name).joined(separator: ", "), colour: Look.ink2)
                    .lineLimit(2)
                if export.state == .unfinished {
                    Note(export.reading ? T("Reading now") : T("Unfinished, can be continued"), colour: Look.title)
                }
            }
        }
        .foregroundStyle(Look.ink)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Look.row)
        .bevel()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One export: what is in it, and what can be done with it.
struct ExportDetailView: View {
    let id: String
    @Binding var path: [Route]
    @State private var export: KeptExport?
    @State private var copy: URL?
    @State private var upload: UploadRequest?
    @State private var problem: String?
    @State private var confirmDelete = false

    private func leave() { if !path.isEmpty { path.removeLast() } }
    private var sendable: Bool {
        guard let export else { return false }
        return export.count > 0 && export.state != .unreadable && !export.reading
    }

    var body: some View {
        Screen(title: T("Export"), back: leave) {
            if let problem { Warning(problem) }
            if let export {
                Panel(title: Language.moment(export.date)) {
                    if export.state == .unreadable {
                        Warning(T("This export cannot be read. It can only be deleted."))
                    } else {
                        Fact(T("Messages"), String(export.count))
                        if export.first != nil { Fact(T("First"), Language.moment(export.first)) }
                        if export.last != nil { Fact(T("Last"), Language.moment(export.last)) }
                    }
                }
                if !export.chats.isEmpty {
                    Panel(title: T("Chats")) {
                        ForEach(export.chats, id: \.name) { Fact($0.name, String($0.count)) }
                    }
                }
                if export.state == .unfinished && !export.reading {
                    Button(T("Continue reading")) { resume() }.buttonStyle(RetroButton())
                }
                if export.reading {
                    Button(T("Show progress")) { path = [.export] }.buttonStyle(RetroButton())
                }
                Button(T("Delete")) { confirmDelete = true }.buttonStyle(RetroButton(danger: true))
            }
        } footer: {
            if sendable {
                Button(T("Send to Hasoub")) { upload = UploadRequest(id: id) }.buttonStyle(RetroButton(primary: true))
                if let copy {
                    ShareLink(item: copy) { Text(T("Save a copy")) }.buttonStyle(RetroButton())
                }
            }
        }
        .sheet(item: $upload) { UploadView(request: $0) }
        .confirmationDialog(T("Delete this export from the iPhone?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(T("Delete"), role: .destructive) { delete() }
        }
        .task { await load() }
    }

    private func load() async {
        export = await ChatExport.shared.list().first { $0.id == id }
        guard sendable else { return }
        do { copy = try await ChatExport.shared.file(of: id) } catch { problem = error.localizedDescription }
    }

    private func resume() {
        Task {
            do {
                try await PageSignal.requireAllowed()
                // The one under way stops first; its run must end before another begins.
                _ = try await ChatExport.shared.withJob { $0.pause() }
                await PageSignal.clear()
                try await ChatList.shared.cancelRequest()
                try await ChatExport.shared.resume(id)
                try await PageSignal.send()
                path = [.export]
            } catch is ExportBusy {
                problem = T("The export under way is paused, but the Shortcut is still reading. Wait a moment, then try again.")
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func delete() {
        Task {
            do {
                if export?.isCurrent == true {
                    _ = try await ChatExport.shared.withJob { $0.pause() }
                    await PageSignal.clear()
                }
                try await ChatExport.shared.delete(id)
                leave()
            } catch is ExportBusy {
                problem = T("The export under way is paused, but the Shortcut is still reading. Wait a moment, then try again.")
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
