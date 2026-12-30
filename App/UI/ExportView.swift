import SwiftUI
import UIKit
import HasoubCore

/// The chat export, one screen per step: chats, dates, start, progress, finished.
struct ExportView: View {
    private enum Step { case loading, chats, dates, check, progress, finished }

    @Environment(\.scenePhase) private var scenePhase
    /// One chosen chat per line.
    @AppStorage("exportChats") private var chosenLines = ""
    @AppStorage("exportRange") private var range = ExportRange.month
    @State private var step = Step.loading
    @State private var from = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
    @State private var to = Date()
    /// When reading was last started or this screen opened, to notice that nothing happens.
    @State private var waitingSince = Date()
    @State private var now = Date()
    @State private var state = ExportState()
    @State private var summary: ExportSummary?
    @State private var file: URL?
    @State private var problem: String?
    @State private var working = false
    /// What the check screen found that starting would delete; nil while it looks.
    @State private var replacing: Replacing?
    @State private var confirmReplace = false
    @State private var scanning = false
    @State private var confirmStop = false
    @State private var confirmDelete = false

    private var job: ImportJob? { state.job }
    private var running: Bool { job?.running ?? false }
    private var chosen: [String] { chosenLines.split(separator: "\n").map(String.init) }
    private var chosenBinding: Binding<[String]> {
        Binding(get: { chosen }, set: { chosenLines = $0.joined(separator: "\n") })
    }
    private var dates: (start: Date, end: Date) {
        range.dates(now: Date(), calendar: .current, from: from, to: to)
    }

    var body: some View {
        // One container that stays while the steps change, so the screen lock has one owner.
        ZStack {
            switch step {
            case .loading: ProgressView()
            case .chats: ChatPickerView(chosen: chosenBinding, isScanning: $scanning, next: { step = .dates })
            case .dates: datesStep
            case .check: checkStep
            case .progress: progressStep
            case .finished: finishedStep
            }
        }
        .navigationTitle(title)
        .keepsScreenOn((step == .progress && running) || (step == .chats && scanning))
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            waitingSince = Date()
            await reload()
            // A run held by a locked phone starts again as soon as hasoub is open.
            if running && job?.held == true { try? await PageSignal.send() }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                now = Date()
                if step == .progress { await reload() }
            }
        }
    }

    private var title: String {
        switch step {
        case .loading: return "Export"
        case .chats: return "Choose chats"
        case .dates: return "Choose dates"
        case .check: return "Ready to start"
        case .progress: return running ? "Reading" : "Paused"
        case .finished: return job?.stopped == true ? "Stopped" : "Finished"
        }
    }

    // MARK: steps

    private var datesStep: some View {
        List {
            problemSection
            Section {
                Picker("Dates", selection: $range) {
                    ForEach(ExportRange.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if range == .custom {
                    DatePicker("From", selection: $from, in: ...Date(), displayedComponents: .date)
                    DatePicker("To", selection: $to, in: ...Date(), displayedComponents: .date)
                }
            } header: {
                Text("Step 2 of 3")
            }
        }
        .stepBar("Next", back: { step = .chats }) { step = .check }
    }

    private var checkStep: some View {
        var replaces = false
        if case .export? = replacing { replaces = true }
        if replacing == .unreadable { replaces = true }
        return List {
            problemSection
            Section {
                LabeledContent("Chats", value: chosen.joined(separator: ", "))
                LabeledContent("From", value: day(dates.start))
                LabeledContent("To", value: day(dates.end))
            } header: {
                Text("Step 3 of 3")
            } footer: {
                Text("Keep hasoub open and the phone unlocked and charging.")
            }
            if case .export(let url, let old)? = replacing {
                Section("Already on this iPhone") {
                    Text("This replaces the export on this iPhone: \(old.count) messages, \(day(old.first)) to \(day(old.last)).")
                    ShareLink("Save it first", item: url)
                }
            }
            if replacing == .unreadable {
                Section("Already on this iPhone") {
                    Text("There is an export here that hasoub cannot read, so it cannot be counted or saved. Starting deletes it.")
                        .foregroundStyle(.red)
                }
            }
        }
        .stepBar(replaces ? "Replace and start" : "Start export", disabled: replacing == nil || working || chosen.isEmpty,
                 back: { step = .dates }) {
            if replacing == .unreadable { confirmReplace = true } else { start() }
        }
        .task { replacing = await ChatExport.shared.replacing() }
        .onDisappear { replacing = nil }
        .confirmationDialog("Delete the export that cannot be read and start a new one?", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("Delete and start", role: .destructive) { start() }
        }
    }

    private var progressStep: some View {
        List {
            problemSection
            if let job {
                Section {
                    VStack(spacing: 10) {
                        Text("\(job.percent)%").font(.system(size: 56, weight: .bold)).monospacedDigit()
                        ProgressView(value: Double(job.percent), total: 100)
                        Text("Reached \(day(job.reached))")
                        Text("\(state.saved) messages read").font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                } footer: {
                    if running { Text("The screen stays on. Keep hasoub open and the phone unlocked and charging.") }
                }
                if running && job.held {
                    Section("Waiting") {
                        Text("The phone was locked, so reading waits. Nothing is skipped. It goes on after unlocking; with hasoub open it goes on at once.")
                        Button("Try again") { nudge() }
                    }
                } else if quiet(job) {
                    Section("Nothing happening?") {
                        Text("Check that the notification automation is on, or run the Shortcut once by hand. A broken run starts again by itself within 10 minutes.")
                        Button("Try again") { nudge() }
                    }
                }
                notes(job)
            }
        }
        .stepBar(running ? "Pause" : "Continue", disabled: working,
                 second: ("Stop", { confirmStop = true })) {
            if running { change { $0.pause() } } else { resume() }
        }
        .confirmationDialog("Stop here? What was read is kept, and you can share it.", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop", role: .destructive) { change { $0.stop() } }
        }
    }

    private var finishedStep: some View {
        List {
            problemSection
            if let job, job.stopped {
                Section {
                    Text("Read up to \(day(job.reached)) (\(job.percent)%).")
                    Button("Continue reading") { resume() }.disabled(working)
                }
            }
            if let summary {
                Section("Your file") {
                    LabeledContent("Messages", value: "\(summary.count)")
                    if let d = summary.first { LabeledContent("First", value: moment(d)) }
                    if let d = summary.last { LabeledContent("Last", value: moment(d)) }
                }
            }
            if let job { notes(job) }
            Section {
                Button("New export") { step = .chats }
                Button("Delete from this iPhone", role: .destructive) { confirmDelete = true }
            }
        }
        .stepBar {
            if let file, (summary?.count ?? 0) > 0 {
                ShareLink(item: file) { Text("Share file").stepButton() }
            } else {
                Button { step = .chats } label: { Text("New export").stepButton() }
            }
        }
        .confirmationDialog("Delete the export from this iPhone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                run {
                    await PageSignal.clear()
                    try await ChatExport.shared.delete()
                    step = .chats
                }
            }
        }
    }

    // MARK: parts

    @ViewBuilder private var problemSection: some View {
        if let problem {
            Section { Text(problem).font(.callout).foregroundStyle(.red) }
        }
    }

    /// What went wrong or looks wrong, on the progress and finished screens.
    @ViewBuilder private func notes(_ job: ImportJob) -> some View {
        if job.stuck {
            warning("Stopped: the same dates failed several times. Check the Shortcut, then tap Continue.")
        }
        if job.problem == .noNames {
            warning("No chat names arrived. In \"Messages to read\" set Chat names to Message > Conversation.")
        }
        if state.unreadable > 0 {
            warning("\(state.unreadable) messages could not be read. Check Format Date (ISO 8601 with time) and the Dictionary rows chat, date, body.")
        }
        if let limit = job.cutOffAt {
            warning("Find Message seems to stop at \(limit) messages. Set its Limit to \(ImportJob.pageLimit). Meanwhile hasoub reads shorter stretches of dates, which is slower.")
        }
        if job.overfull > 0 {
            warning("\(job.overfull) moments held too many messages; some may be missing.")
        }
        if job.openedInFull > 0 {
            Section { Text("Slow: the chat names did not line up with the messages \(job.openedInFull) times, so every message was opened.").font(.callout) }
        }
        if job.finished && job.lookedAt > 0 && state.saved == 0 {
            Section {
                Text("No message of the chosen chats was found in these dates. If you expected some, compare the names:")
                    .font(.callout).foregroundStyle(.red)
                NavigationLink("Names met in these dates (\(job.seen.count))") {
                    List(job.seen, id: \.self) { Text($0).textSelection(.enabled) }
                        .navigationTitle("Names met")
                }
            }
        }
        if job.finished && job.lookedAt == 0 {
            warning("No message was found at all. Check the two dates in Find Message.")
        }
    }

    private func warning(_ text: String) -> some View {
        Section { Text(text).font(.callout).foregroundStyle(.red) }
    }

    /// Reading, but no sign of the Shortcut for a while.
    private func quiet(_ job: ImportJob) -> Bool {
        guard job.running else { return false }
        let last = max(job.lastActivity ?? waitingSince, waitingSince)
        return now.timeIntervalSince(last) > (job.begun ? 90 : 45)
    }

    private func day(_ date: Date?) -> String { date?.formatted(date: .abbreviated, time: .omitted) ?? "?" }
    private func moment(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }

    // MARK: actions

    private func start() {
        let wanted = chosen, dates = self.dates
        waitingSince = Date()
        run {
            try await PageSignal.requireAllowed()
            await PageSignal.clear()
            try await ChatList.shared.cancelRequest()
            try await ChatExport.shared.start(wanted: wanted, from: dates.start, to: dates.end)
            step = .progress
            try await PageSignal.send()
        }
    }

    private func resume() {
        waitingSince = Date()
        run {
            try await PageSignal.requireAllowed()
            await PageSignal.clear()
            try await ChatList.shared.cancelRequest()
            _ = try await ChatExport.shared.withJob { $0.resume() }
            step = .progress
            try await PageSignal.send()
        }
    }

    private func nudge() {
        waitingSince = Date()
        run {
            try await PageSignal.requireAllowed()
            await PageSignal.clear()
            try await PageSignal.send()
        }
    }

    private func change(_ work: @escaping @Sendable (inout ImportJob) -> Void) {
        run {
            await PageSignal.clear()
            _ = try await ChatExport.shared.withJob(work)
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        working = true
        Task { @MainActor in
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

    /// Reads what is stored and moves to the screen it calls for.
    private func reload() async {
        do {
            state = try await ChatExport.shared.state()
            let screen = ExportScreen.of(job: state.job, hasMessages: await ChatExport.shared.hasMessages())
            let next: Step
            switch screen {
            case .progress: next = .progress
            // "New export" leaves the finished screen for the first steps; stay there.
            case .finished: next = step == .loading || step == .progress ? .finished : step
            case .setup: next = step == .loading || step == .progress || step == .finished ? .chats : step
            }
            if next == .finished {
                let built = try await ChatExport.shared.buildFile()
                file = built.url
                summary = built.summary
            }
            step = next
        } catch {
            file = nil
            summary = nil
            problem = error.localizedDescription
            if step == .loading { step = .chats }
        }
    }
}

// MARK: - the buttons at the bottom of a step

extension View {
    /// The one main button of a screen.
    func stepButton() -> some View {
        font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
            .foregroundStyle(.white).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12))
    }

    func stepBar<Main: View>(back: (() -> Void)? = nil, second: (String, () -> Void)? = nil,
                             @ViewBuilder main: () -> Main) -> some View {
        let button = main()
        return safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                if let second {
                    Button(second.0, role: .destructive, action: second.1)
                }
                HStack(spacing: 10) {
                    if let back {
                        Button(action: back) {
                            Text("Back").font(.headline).padding(.vertical, 14).padding(.horizontal, 24)
                                .background(Color(.systemGray5), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    button
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(.systemGroupedBackground))
        }
    }

    func stepBar(_ title: String, disabled: Bool = false, back: (() -> Void)? = nil,
                 second: (String, () -> Void)? = nil, action: @escaping () -> Void) -> some View {
        stepBar(back: back, second: second) {
            Button(action: action) { Text(title).stepButton() }
                .disabled(disabled)
                .opacity(disabled ? 0.4 : 1)
        }
    }

    /// Like a video player: the screen does not sleep while `on` and hasoub is in front.
    func keepsScreenOn(_ on: Bool) -> some View { modifier(KeepScreenOn(on: on)) }
}

private struct KeepScreenOn: ViewModifier {
    let on: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear { set(on) }
            .onChange(of: on) { _, on in set(on) }
            .onChange(of: scenePhase) { _, phase in set(on && phase == .active) }
            .onDisappear { set(false) }
    }

    private func set(_ value: Bool) { UIApplication.shared.isIdleTimerDisabled = value }
}
