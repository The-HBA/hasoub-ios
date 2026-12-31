import SwiftUI
import UIKit
import HasoubCore

/// The chat export, one screen per step: chats, dates, start, progress, finished.
struct ExportView: View {
    enum Step { case loading, chats, dates, check, progress, finished }

    @Binding var path: [Route]
    @Environment(\.scenePhase) private var scenePhase
    /// One chosen chat per line.
    @AppStorage("exportChats") private var chosenLines = ""
    @AppStorage("exportRange") private var range = ExportRange.month
    @State var step = Demo.step ?? Step.loading
    @State private var from = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
    @State private var to = Date()
    /// When reading was last started or this screen opened, to notice that nothing happens.
    @State private var waitingSince = Date()
    @State private var now = Date()
    @State private var state = ExportState()
    @State private var current: KeptExport?
    @State private var problem: String?
    @State private var working = false
    @State private var scanning = false
    @State private var confirmStop = false
    @State private var copy: URL?
    @State private var upload: UploadRequest?

    private var job: ImportJob? { state.job }
    private var running: Bool { job?.running ?? false }
    private var chosen: [String] { chosenLines.split(separator: "\n").map(String.init) }
    private var chosenBinding: Binding<[String]> {
        Binding(get: { chosen }, set: { chosenLines = $0.joined(separator: "\n") })
    }
    private var dates: (start: Date, end: Date) {
        range.dates(now: Date(), calendar: .current, from: from, to: to)
    }
    private func leave() { if !path.isEmpty { path.removeLast() } }

    var body: some View {
        // One container that stays while the steps change, so the screen lock has one owner.
        ZStack {
            switch step {
            case .loading: Screen(title: T("Export"), back: leave) { Note(T("Loading")) }
            case .chats: ChatPickerView(chosen: chosenBinding, isScanning: $scanning, back: leave, next: { step = .dates })
            case .dates: datesStep
            case .check: checkStep
            case .progress: progressStep
            case .finished: finishedStep
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .keepsScreenOn((step == .progress && running) || (step == .chats && scanning))
        .sheet(item: $upload) { UploadView(request: $0) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            waitingSince = Date()
            await reload()
            // A run held by a locked phone starts again as soon as Hasoub is open.
            if running && job?.held == true { try? await PageSignal.send() }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                now = Date()
                if step == .progress { await reload() }
            }
        }
    }

    // MARK: steps

    private var datesStep: some View {
        Screen(title: T("Choose dates"), back: { step = .chats }) {
            problemNote
            Panel(title: T("Step 2 of 3")) {
                ForEach(ExportRange.allCases, id: \.self) { r in
                    CheckRow(text: T(r.title), on: range == r, radio: true) { range = r }
                }
                if range == .custom {
                    DatePicker(T("From"), selection: $from, in: ...Date(), displayedComponents: .date).pixel()
                    DatePicker(T("To"), selection: $to, in: ...Date(), displayedComponents: .date).pixel()
                }
            }
        } footer: {
            Button(T("Next")) { step = .check }.buttonStyle(RetroButton(primary: true))
        }
    }

    private var checkStep: some View {
        Screen(title: T("Ready to start"), back: { step = .dates }) {
            problemNote
            Panel(title: T("Step 3 of 3")) {
                Fact(T("Chats"), chosen.joined(separator: ", "))
                Fact(T("From"), Language.day(dates.start))
                Fact(T("To"), Language.day(dates.end))
                Note(T("Keep Hasoub open and the phone unlocked and charging."), colour: Look.ink2)
                if current != nil {
                    Note(T("The export you have now stays in My exports."), colour: Look.ink2)
                }
            }
        } footer: {
            Button(T("Start export")) { start() }
                .buttonStyle(RetroButton(primary: true))
                .disabled(working || chosen.isEmpty)
        }
    }

    private var progressStep: some View {
        Screen(title: running ? T("Reading") : T("Paused"), back: leave) {
            problemNote
            if let job {
                Panel {
                    Text("\(job.percent)%").pixel(48, bold: true).frame(maxWidth: .infinity)
                    BlockBar(fraction: Double(job.percent) / 100)
                    Note(T("Reached %@", Language.day(job.reached)))
                    Note(T("Messages read: %@", String(state.saved)), colour: Look.ink2)
                    if running {
                        Note(T("The screen stays on. Keep Hasoub open and the phone unlocked and charging."), colour: Look.ink2)
                    }
                }
                if running && job.held {
                    Panel(title: T("Waiting")) {
                        Note(T("The phone was locked, so reading waits. Nothing is skipped. It goes on after unlocking; with Hasoub open it goes on at once."))
                        Button(T("Try again")) { nudge() }.buttonStyle(RetroButton())
                    }
                } else if quiet(job) {
                    Panel(title: T("Nothing happening?")) {
                        Note(T("Check that the notification automation is on, or run the Shortcut once by hand. A broken run starts again by itself within 10 minutes."))
                        Button(T("Try again")) { nudge() }.buttonStyle(RetroButton())
                    }
                }
                notes(job)
            }
        } footer: {
            Button(running ? T("Pause") : T("Continue")) {
                if running { change { $0.pause() } } else { resume() }
            }
            .buttonStyle(RetroButton(primary: true))
            .disabled(working)
            Button(T("Stop")) { confirmStop = true }.buttonStyle(RetroButton(danger: true))
        }
        .confirmationDialog(T("Stop here? What was read is kept, and you can send it."), isPresented: $confirmStop,
                            titleVisibility: .visible) {
            Button(T("Stop"), role: .destructive) { change { $0.stop() } }
        }
    }

    private var finishedStep: some View {
        let stopped = job?.stopped == true
        let count = current?.count ?? 0
        return Screen(title: stopped ? T("Stopped") : T("Finished"), back: leave) {
            problemNote
            if let job, stopped {
                Panel {
                    Note(T("Read up to %@ (%@%%).", Language.day(job.reached), String(job.percent)))
                    Button(T("Continue reading")) { resume() }.buttonStyle(RetroButton()).disabled(working)
                }
            }
            if let current {
                Panel(title: T("Your export")) {
                    Fact(T("Messages"), String(current.count))
                    if current.first != nil { Fact(T("First"), Language.moment(current.first)) }
                    if current.last != nil { Fact(T("Last"), Language.moment(current.last)) }
                }
            }
            if let job { notes(job) }
            Button(T("My exports")) { path.append(.exports) }.buttonStyle(RetroButton())
            Button(T("New export")) { step = .chats }.buttonStyle(RetroButton())
        } footer: {
            if let current, count > 0 {
                Button(T("Send to Hasoub")) { upload = UploadRequest(id: current.id) }
                    .buttonStyle(RetroButton(primary: true))
            }
            if let copy, count > 0 {
                ShareLink(item: copy) { Text(T("Save a copy")) }.buttonStyle(RetroButton())
            }
        }
    }

    // MARK: parts

    @ViewBuilder private var problemNote: some View {
        if let problem { Warning(problem) }
    }

    /// What went wrong or looks wrong, on the progress and finished screens.
    @ViewBuilder private func notes(_ job: ImportJob) -> some View {
        if job.stuck {
            Warning(T("Stopped: the same dates failed several times. Check the Shortcut, then tap Continue."))
        }
        if job.problem == .noNames {
            Warning(T("No chat names arrived. In \"Messages to read\" set Chat names to Message > Conversation."))
        }
        if state.unreadable > 0 {
            Warning(T("Messages that could not be read: %@. Check Format Date (ISO 8601 with time) and the Dictionary rows chat, date, body.", String(state.unreadable)))
        }
        if let limit = job.cutOffAt {
            Warning(T("Find Message seems to stop at %@ messages. Set its Limit to %@. Meanwhile Hasoub reads shorter stretches of dates, which is slower.", String(limit), String(ImportJob.pageLimit)))
        }
        if job.overfull > 0 {
            Warning(T("Moments with too many messages: %@. Some may be missing.", String(job.overfull)))
        }
        if job.openedInFull > 0 {
            Note(T("Slow: the chat names did not line up with the messages (%@ times), so every message was opened.", String(job.openedInFull)))
        }
        if job.finished && job.lookedAt > 0 && state.saved == 0 && (current?.count ?? 0) == 0 {
            Panel(title: T("Names met in these dates")) {
                Warning(T("No message of the chosen chats was found in these dates. If you expected some, compare the names:"))
                ForEach(job.seen, id: \.self) { Text($0).pixel().textSelection(.enabled) }
            }
        }
        if state.nothingFound {
            Warning(T("No message was found at all. Check the two dates in Find Message."))
        }
    }

    /// Reading, but no sign of the Shortcut for a while.
    private func quiet(_ job: ImportJob) -> Bool {
        guard job.running else { return false }
        let last = max(job.lastActivity ?? waitingSince, waitingSince)
        return now.timeIntervalSince(last) > (job.begun ? 90 : 45)
    }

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
            } catch is ExportBusy {
                problem = T("The Shortcut is still reading. Wait a moment, then try again.")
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
            if Demo.step != nil { step = Demo.step! } else { step = next }
            if step == .finished || step == .check {
                current = await ChatExport.shared.list().first { $0.isCurrent }
                if step == .finished, let current, current.count > 0 {
                    copy = try await ChatExport.shared.file(of: current.id)
                }
            }
        } catch {
            current = nil
            copy = nil
            problem = error.localizedDescription
            if step == .loading { step = .chats }
        }
    }
}
