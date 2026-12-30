import SwiftUI
import UIKit
import HasoubCore

/// The chat export: what was collected, sharing it, deleting it, and the Shortcut's instructions.
struct ExportView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var summary: ExportSummary?
    @State private var state = ExportState()
    @State private var file: URL?
    @State private var problem: String?
    @State private var loading = false
    @State private var confirmDelete = false
    @State private var copied = false

    var body: some View {
        List {
            Section("Export") {
                if loading {
                    ProgressView()
                } else {
                    LabeledContent("Messages", value: "\(summary?.count ?? 0)")
                    if let d = summary?.first { LabeledContent("First", value: d.formatted(date: .abbreviated, time: .shortened)) }
                    if let d = summary?.last { LabeledContent("Last", value: d.formatted(date: .abbreviated, time: .shortened)) }
                }
                if state.pages > 0 {
                    LabeledContent("Pages looked at", value: "\(state.pages)")
                    LabeledContent("Messages looked at", value: "\(state.messagesLookedAt)")
                    if let d = state.reached { LabeledContent("Reached", value: d.formatted(date: .abbreviated, time: .shortened)) }
                    if state.pagesOpenedInFull > 0 {
                        LabeledContent("Pages opened in full (slow)", value: "\(state.pagesOpenedInFull)")
                    }
                }
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                if let file, !loading, (summary?.count ?? 0) > 0 {
                    ShareLink("Share file", item: file)
                }
                Button("Refresh") { Task { await reload() } }
                Button("Delete", role: .destructive) { confirmDelete = true }
            }

            if !state.chatNames.isEmpty {
                Section {
                    NavigationLink("Chat names seen (\(state.chatNames.count))") {
                        List(state.chatNames.sorted { ($0.value, $1.key) > ($1.value, $0.key) }, id: \.key) { entry in
                            LabeledContent(entry.key, value: "\(entry.value)")
                        }
                        .navigationTitle("Chat names")
                    }
                }
            }

            Section("Before the first run") {
                ForEach(ShortcutGuide.before, id: \.self) { Text($0).font(.callout) }
            }

            Section {
                ForEach(Array(ShortcutGuide.steps.enumerated()), id: \.offset) { index, step in
                    Text("\(index + 1). \(step)").font(.callout)
                }
                Text(ShortcutGuide.after).font(.callout)
                Button(copied ? "Copied" : "Copy the prompt for the Shortcuts builder") {
                    UIPasteboard.general.string = ShortcutGuide.prompt
                    copied = true
                }
            } header: {
                Text("The Shortcut")
            }
        }
        .navigationTitle("Chat export")
        .task { await reload() }
        .refreshable { await reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await reload() } }
        }
        .confirmationDialog("Delete the export from this iPhone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    do { try await ChatExport.shared.delete() } catch { problem = error.localizedDescription }
                    await reload()
                }
            }
        }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            state = try await ChatExport.shared.state()
            let built = try await ChatExport.shared.buildFile()
            file = built.url
            summary = built.summary
            problem = nil
        } catch {
            file = nil
            summary = nil
            problem = error.localizedDescription
        }
    }
}
