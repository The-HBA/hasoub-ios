import SwiftUI
import HasoubCore

/// The chat export: choosing senders and dates, progress, sharing and deleting the file.
struct ExportView: View {
    @Environment(\.scenePhase) private var scenePhase
    /// One chosen chat per line.
    @AppStorage("exportChats") private var chosenLines = ""
    @AppStorage("exportRange") private var range = ExportRange.month
    @State private var from = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var startedAt: Date?
    @State private var notStarted = false
    @State private var state = ExportState()
    @State private var summary: ExportSummary?
    @State private var file: URL?
    @State private var problem: String?
    @State private var working = false
    @State private var confirmStart = false
    @State private var confirmDelete = false

    private var job: ImportJob? { state.job }
    private var running: Bool { job?.running ?? false }
    private var chosen: [String] { chosenLines.split(separator: "\n").map(String.init) }
    private var chosenBinding: Binding<[String]> {
        Binding(get: { chosen }, set: { chosenLines = $0.joined(separator: "\n") })
    }

    var body: some View {
        List {
            if let problem {
                Section { Text(problem).font(.callout).foregroundStyle(.red) }
            }

            Section {
                NavigationLink {
                    ChatPickerView(chosen: chosenBinding, exportRunning: running)
                } label: {
                    LabeledContent("Chats", value: chosen.isEmpty ? "Choose" : chosen.joined(separator: ", "))
                        .lineLimit(2)
                }
                Picker("Dates", selection: $range) {
                    ForEach(ExportRange.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if range == .custom {
                    DatePicker("From", selection: $from, in: ...Date(), displayedComponents: .date)
                    DatePicker("To", selection: $to, in: ...Date(), displayedComponents: .date)
                }
                Button("Start export") {
                    Task {
                        if await ChatExport.shared.hasMessages() { confirmStart = true } else { start() }
                    }
                }
                .disabled(working || running || chosen.isEmpty)
            } header: {
                Text("New export")
            } footer: {
                Text("Every message is saved as it is read. Pause keeps what is there, and you can share it; Continue goes on.")
            }

            if let job {
                Section("Progress") {
                    ProgressView(value: job.progress)
                    LabeledContent("State", value: status(job))
                    LabeledContent("Dates", value: "\(day(job.start)) to \(day(job.end))")
                    LabeledContent("Reached", value: day(job.from))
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
                    if job.openedInFull > 0 {
                        LabeledContent("Pages opened in full (slow)", value: "\(job.openedInFull)")
                    }
                    if job.problem == .noNames {
                        Text("No chat names arrived. In \"Messages to read\" set Chat names to Message > Conversation.")
                            .font(.callout).foregroundStyle(.red)
                    }
                    if notStarted {
                        Text("The Shortcut has not started. Is its automation on? You can also run the Shortcut once by hand now.")
                            .font(.callout).foregroundStyle(.red)
                    }
                    if job.finished && job.lookedAt > 0 && state.saved == 0 {
                        Text("No message of the chosen chats was found in these dates. If you expected some, compare the names:")
                            .font(.callout).foregroundStyle(.red)
                        NavigationLink("Names met in these dates (\(job.seen.count))") {
                            List(job.seen, id: \.self) { Text($0).textSelection(.enabled) }
                                .navigationTitle("Names met")
                        }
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
                notStarted = running && job?.begun == false && startedAt.map { Date().timeIntervalSince($0) > 45 } ?? false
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
        if job.problem != nil { return "Stopped: check the Shortcut" }
        return job.running ? "Reading" : "Paused"
    }

    private func start() {
        let wanted = chosen
        let dates = range.dates(now: Date(), calendar: .current, from: from, to: to)
        startedAt = Date()
        run {
            try await PageSignal.requireAllowed()
            await PageSignal.clear()
            try await ChatList.shared.cancelRequest()
            try await ChatExport.shared.start(wanted: wanted, from: dates.start, to: dates.end)
            try await PageSignal.send()
        }
    }

    private func resume() {
        run {
            try await PageSignal.requireAllowed()
            await PageSignal.clear()
            try await ChatList.shared.cancelRequest()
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

    private func day(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }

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
