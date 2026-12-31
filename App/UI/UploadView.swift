import SwiftUI
import HasoubCore

struct UploadRequest: Identifiable {
    let id: String
}

/// Sends one export to the paired Hasoub. Opened only by a tap on "Send to Hasoub".
struct UploadView: View {
    let request: UploadRequest

    enum Phase: Equatable {
        case preparing
        case sending(Int, Int)
        case done(Int)
        case failed(UploadFailure)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var phase = Demo.upload ?? Phase.preparing
    @State private var task: Task<Void, Never>?
    @State private var showPair = false

    private var busy: Bool {
        switch phase {
        case .preparing, .sending: return true
        case .done, .failed: return false
        }
    }

    var body: some View {
        Screen(title: T("Send to Hasoub")) {
            if let host = CaptureStore.shared.pairing?.host { Fact(T("Paired with"), host) }
            switch phase {
            case .preparing:
                Panel { Note(T("Loading")) }
            case .sending(let done, let total):
                Panel {
                    BlockBar(fraction: total == 0 ? 0 : Double(done) / Double(total))
                    Note(T("Sent %@ of %@ messages", String(done), String(total)))
                    Note(T("Keep Hasoub open."), colour: Look.ink2)
                }
            case .done(let count):
                Panel(title: T("Sent")) {
                    Note(T("Messages sent: %@", String(count)), colour: Look.pos)
                    Note(T("Now open Hasoub on your computer or phone: the export is waiting there. It waits 14 days."))
                }
            case .failed(let failure):
                Warning(Self.words(failure))
            }
        } footer: {
            if busy {
                Button(T("Cancel")) { task?.cancel(); dismiss() }.buttonStyle(RetroButton())
            } else if case .done = phase {
                Button(T("Done")) { dismiss() }.buttonStyle(RetroButton(primary: true))
            } else {
                if phase == .failed(.notPaired) || phase == .failed(.wrongToken) || phase == .failed(.refused) {
                    Button(T("Pair with Hasoub")) { showPair = true }.buttonStyle(RetroButton(primary: true))
                }
                Button(T("Try again")) { send() }.buttonStyle(RetroButton())
                Button(T("Close")) { dismiss() }.buttonStyle(RetroButton())
            }
        }
        .keepsScreenOn(busy)
        .interactiveDismissDisabled(busy)
        .sheet(isPresented: $showPair) { PairView().environmentObject(CaptureStore.shared) }
        .onAppear { if task == nil && Demo.upload == nil { send() } }
        .onDisappear { if !showPair { task?.cancel() } }
    }

    private func send() {
        task?.cancel()
        phase = .preparing
        let id = request.id
        task = Task { @MainActor in
            do {
                CaptureStore.shared.reload()
                guard let pairing = CaptureStore.shared.pairing else { throw UploadFailure.notPaired }
                let plan = try await ChatExport.shared.uploadPlan(of: id)
                let uploader = Uploader(pairing: pairing) { try await Sender.post($0) }
                let count = try await uploader.upload(plan) { done, total in
                    Task { @MainActor in
                        // A late report must not replace the answer.
                        if busy { phase = .sending(done, total) }
                    }
                }
                phase = .done(count)
            } catch is CancellationError {
            } catch let failure as UploadFailure {
                phase = .failed(failure)
            } catch {
                phase = .failed(.cannotRead)
            }
        }
    }

    static func words(_ failure: UploadFailure) -> String {
        switch failure {
        case .notPaired: return T("This iPhone is not paired with Hasoub. Pair it, then send again.")
        case .offline: return T("No connection to Hasoub. Check the network, then try again. It goes on where it stopped.")
        case .wrongToken: return T("Hasoub refused this iPhone's token. Pair again with a new code.")
        case .refused: return T("Refused before the token was checked (the proxy or its secret). Pair again so the extra headers are right.")
        case .serverTooOld: return T("This Hasoub cannot take exports yet. Update Hasoub, or let your proxy pass /ingest/upload. You can also save a copy and add the file in Hasoub.")
        case .tooLarge: return T("The export is too large for Hasoub (at most 200000 messages or 64 MB of text). Export fewer chats or dates.")
        case .tooManyTries: return T("Too many wrong tries from this address. Wait a while, then try again.")
        case .tooManyWaiting: return T("Three exports already wait in Hasoub. Open Hasoub, use or delete one, then send again.")
        case .dropped: return T("Hasoub no longer has this upload. Try again to send it from the start.")
        case .notHasoub: return T("The address answered, but not as Hasoub (a sign-in page or a proxy?). Try again.")
        case .empty: return T("This export has no messages.")
        case .cannotRead: return T("This export could not be read from the iPhone. Unlock the phone and try again.")
        case .server(let status): return T("Hasoub answered with error %@. Try again.", String(status))
        }
    }
}
