import SwiftUI
import HasoubCore

/// The chat export: choosing senders and dates, progress, sharing and deleting the file.
struct ExportView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("exportSenders") private var senders = ""
    @State private var from = Calendar.current.date(byAdding: .month, value: -3, to: Date()) ?? Date()
    @State private var state = ExportState()
    @State private var summary: ExportSummary?
    @State private var file: URL?
    @State private var problem: String?
    @State private var working = false
    @State private var confirmStart = false
    @State private var confirmDelete = false

    private var job: ImportJob? { state.job }
    private var running: Bool { job?.running ?? false }

    var body: some View {
        List {
            if let problem {
                Section { Text(problem).font(.callout).foregroundStyle(.red) }
            }

            Section {
                TextField("Senders, separated by |", text: $senders)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                DatePicker("From", selection: $from, in: ...Date(), displayedComponents: .date)
                Button("Start export") {
                    Task {
                        if await ChatExport.shared.hasMessages() { confirmStart = true } else { start() }
                    }
                }
                .disabled(working || running || Senders.parse(senders).isEmpty)
            } header: {
                Text("New export")
            } footer: {
                Text("Type each sender as Messages shows it. Try 3 months first.")
            }

            if let job {
                Section("Progress") {
                    ProgressView(value: job.progress)
                    LabeledContent("State", value: status(job))
                    LabeledContent("Reached", value: job.from.formatted(date: .abbreviated, time: .omitted))
                    LabeledContent("Pages read", value: "\(job.pages)")
                    LabeledContent("Messages looked at", value: "\(job.lookedAt)")
                    LabeledContent("Saved", value: "\(state.saved)")
                    if state.unreadable > 0 {
                        Text("\(state.unreadable) messages could not be read. Check Format Date (ISO 8601 with time) and the Dictionary rows chat, date, body.")
                            .font(.callout).foregroundStyle(.red)
                    }
                    if job.overfull > 0 {
                        Text("\(job.overfull) moments held too many messages; some may be missing.").font(.callout)
                    }
                    if job.finished && job.lookedAt == 0 {
                        Text("No message was found at all. Check the two dates in Find Message.")
                            .font(.callout).foregroundStyle(.red)
                    }
                    if running {
                        Button("Pause") { change { $0.pause() } }
                    } else if !job.finished {
                        Button("Continue") { resume() }.disabled(working)
                    }
                }
            }

            if let file, let summary, summary.count > 0, !running {
                Section("File") {
                    LabeledContent("Messages", value: "\(summary.count)")
                    if let d = summary.first { LabeledContent("First", value: d.formatted(date: .abbreviated, time: .shortened)) }
                    if let d = summary.last { LabeledContent("Last", value: d.formatted(date: .abbreviated, time: .shortened)) }
                    ShareLink("Share file", item: file)
                    Button("Delete", role: .destructive) { confirmDelete = true }
                }
            }

            Section("The Shortcut") {
                ForEach(Array(ShortcutGuide.steps.enumerated()), id: \.offset) { index, step in
                    Text("\(index + 1). \(step)").font(.callout)
                }
                Text(ShortcutGuide.trigger).font(.callout)
            }
        }
        .navigationTitle("Chat export")
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await reload()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if running { await reload() }
            }
        }
        .refreshable { await reload() }
        .confirmationDialog("Start again? The export on this iPhone is deleted first.", isPresented: $confirmStart, titleVisibility: .visible) {
            Button("Delete and start", role: .destructive) { start() }
        }
        .confirmationDialog("Delete the export from this iPhone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                run {
                    await PageSignal.clear()
                    try await ChatExport.shared.delete()
                }
            }
        }
    }

    private func status(_ job: ImportJob) -> String {
        if job.finished { return "Finished" }
        if job.stuck { return "Stopped: one page failed several times" }
        return job.running ? "Reading" : "Paused"
    }

    private func start() {
        let wanted = Senders.parse(senders)
        let day = Calendar.current.startOfDay(for: from)
        run {
            try await askForNotifications()
            await PageSignal.clear()
            try await ChatExport.shared.start(wanted: wanted, from: day, to: Date())
            try await PageSignal.send()
        }
    }

    private func resume() {
        run {
            try await askForNotifications()
            await PageSignal.clear()
            _ = try await ChatExport.shared.withJob { $0.resume() }
            try await PageSignal.send()
        }
    }

    private func change(_ work: @escaping @Sendable (inout ImportJob) -> Void) {
        run {
            await PageSignal.clear()
            _ = try await ChatExport.shared.withJob(work)
        }
    }

    private func askForNotifications() async throws {
        guard try await PageSignal.allowed() else {
            throw ExportProblem(errorDescription: "Allow notifications for hasoub in iOS Settings. They start the Shortcut for every page.")
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        Task {
            do {
                try await work()
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
            await reload()
            working = false
        }
    }

    private func reload() async {
        do {
            state = try await ChatExport.shared.state()
            guard !running else { return }
            let built = try await ChatExport.shared.buildFile()
            file = built.url
            summary = built.summary
        } catch {
            file = nil
            summary = nil
            problem = error.localizedDescription
        }
    }
}

struct ExportProblem: LocalizedError {
    var errorDescription: String?
}
