import SwiftUI
import HasoubCore

/// The places one can go from the first screen.
enum Route: Hashable {
    case export
    case exports
    case detail(String)
}

struct ContentView: View {
    @EnvironmentObject var store: CaptureStore
    @State private var showPair = false
    @State private var showGuide = false
    @State private var confirmUnpair = false
    @State private var exportCount = 0
    @State var path: [Route] = []
    @State private var routed = false

    var body: some View {
        NavigationStack(path: $path) {
            home
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .export: ExportView(path: $path)
                    case .exports: ExportsView(path: $path)
                    case .detail(let id): ExportDetailView(id: id, path: $path)
                    }
                }
        }
        .sheet(isPresented: $showPair) { PairView().environmentObject(store) }
        .sheet(isPresented: $showGuide) { GuideView() }
    }

    private var home: some View {
        Screen(title: T("Hasoub")) {
            Panel(title: T("Chat export")) {
                Button(T("Export chats")) { path.append(.export) }.buttonStyle(RetroButton(primary: true))
                Button(T("My exports (%@)", String(exportCount))) { path.append(.exports) }.buttonStyle(RetroButton())
            }

            Panel(title: T("Your Hasoub")) {
                if let p = store.pairing {
                    Fact(T("Paired with"), p.host)
                    if !p.headers.isEmpty { Fact(T("Extra proxy headers"), String(p.headers.count)) }
                    Button(T("Pair again")) { showPair = true }.buttonStyle(RetroButton())
                    Button(T("Unpair")) { confirmUnpair = true }.buttonStyle(RetroButton(danger: true))
                } else {
                    Note(T("Not paired yet. In Hasoub open Settings > Phone setup, show the pairing code, then scan it or paste its text here."))
                    Button(T("Pair with Hasoub")) { showPair = true }.buttonStyle(RetroButton(primary: true))
                }
            }

            Panel(title: T("Sending")) {
                Fact(T("Waiting to send"), String(store.file.queue.waiting.count))
                Fact(T("Sent in the last 14 days"), String(store.file.queue.sent.count))
                if let at = store.file.lastCaptureAt { Fact(T("Last capture"), Language.moment(at)) }
                if let at = store.file.queue.lastSendAt { Fact(T("Last delivery"), Language.moment(at)) }
                if let result = store.lastResultText {
                    VStack(alignment: .leading, spacing: 2) {
                        Note(T("Last result"), colour: Look.ink2)
                        Note(result)
                    }
                }
                Button(store.sending ? T("Sending...") : T("Send waiting messages now")) {
                    Task { _ = await store.sendWaiting() }
                }
                .buttonStyle(RetroButton())
                .disabled(store.sending || store.pairing == nil || store.file.queue.waiting.isEmpty)
            }

            Panel(title: T("App")) {
                Fact(T("Version"), AppInfo.version)
                if let days = AppInfo.daysUntilExpiry {
                    Fact(T("Expires in"), days <= 0 ? T("expired: refresh in SideStore") : T("Days: %@", String(days)))
                }
                Button(T("How to set up the Shortcut")) { showGuide = true }.buttonStyle(RetroButton())
            }

            Panel(title: T("Received from Shortcuts")) {
                if store.file.received.isEmpty {
                    Note(T("Nothing received yet. Run a Shortcut that uses \"Send to hasoub\"."), colour: Look.ink2)
                }
                ForEach(store.file.received) { e in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(e.sender.isEmpty ? T("(no sender)") : e.sender).pixel(16, bold: true)
                        Text(e.body).pixel().lineLimit(4)
                        Note(T(e.result) + " · " + T("Received %@", Language.moment(e.at))
                             + (e.date.map { " · " + T("message date %@", $0) } ?? ""), colour: Look.ink2)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Look.row)
                    .accessibilityElement(children: .combine)
                }
                if !store.file.received.isEmpty {
                    Button(T("Clear list")) { store.clearReceivedList() }.buttonStyle(RetroButton())
                }
            }
        }
        .refreshable { store.reload() }
        .onAppear { Task { exportCount = await ChatExport.shared.list().count } }
        .task {
            // Once per launch: an export under way or done opens straight away.
            guard !routed, !Demo.active else { return }
            routed = true
            let job = (try? await ChatExport.shared.state())?.job
            let has = await ChatExport.shared.hasMessages()
            if ExportScreen.of(job: job, hasMessages: has) != .setup && path.isEmpty { path = [.export] }
        }
        .confirmationDialog(T("Unpair this phone? Waiting messages stay on the phone."), isPresented: $confirmUnpair,
                            titleVisibility: .visible) {
            Button(T("Unpair"), role: .destructive) { store.unpair() }
        }
    }
}

/// Version and, for a sideloaded app, the days until its provisioning profile expires.
enum AppInfo {
    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    static var daysUntilExpiry: Int? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>") else { return nil }
        let plistText = String(text[start.lowerBound..<end.upperBound])
        guard let plistData = plistText.data(using: .isoLatin1),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let expiry = plist["ExpirationDate"] as? Date else { return nil }
        return Calendar.current.dateComponents([.day], from: Date(), to: expiry).day
    }
}
