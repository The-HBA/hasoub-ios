import SwiftUI
import HasoubCore

struct ContentView: View {
    @EnvironmentObject var store: CaptureStore
    @State private var showPair = false
    @State private var showGuide = false
    @State private var confirmUnpair = false
    @State private var path: [String] = []
    @State private var routed = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("hasoub") {
                    if let p = store.pairing {
                        LabeledContent("Paired with", value: p.host)
                        if !p.headers.isEmpty {
                            LabeledContent("Extra proxy headers", value: "\(p.headers.count)")
                        }
                        Button("Pair again") { showPair = true }
                        Button("Unpair", role: .destructive) { confirmUnpair = true }
                    } else {
                        Text("Not paired yet. In hasoub open Settings > Phone setup, show the pairing code, then scan it or paste its text here.")
                            .font(.callout)
                        Button("Pair with hasoub") { showPair = true }
                    }
                }

                Section("Sending") {
                    LabeledContent("Waiting to send", value: "\(store.file.queue.waiting.count)")
                    LabeledContent("Sent in the last 14 days", value: "\(store.file.queue.sent.count)")
                    if let at = store.file.lastCaptureAt {
                        LabeledContent("Last capture", value: at.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let at = store.file.queue.lastSendAt {
                        LabeledContent("Last delivery", value: at.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let r = store.file.lastResult {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Last result").font(.caption).foregroundStyle(.secondary)
                            Text(r).font(.callout)
                        }
                    }
                    Button {
                        Task { _ = await store.sendWaiting() }
                    } label: {
                        if store.sending { ProgressView() } else { Text("Send waiting messages now") }
                    }
                    .disabled(store.sending || store.pairing == nil || store.file.queue.waiting.isEmpty)
                }

                Section("Chat export") {
                    NavigationLink("Export chats to a file", value: "export")
                }

                Section("App") {
                    LabeledContent("Version", value: AppInfo.version)
                    if let days = AppInfo.daysUntilExpiry {
                        LabeledContent("Expires in", value: days <= 0 ? "expired: refresh in SideStore" : "\(days) days")
                    }
                    Button("How to set up the Shortcut") { showGuide = true }
                }

                Section {
                    if store.file.received.isEmpty {
                        Text("Nothing received yet. Run a Shortcut that uses \"Send to hasoub\".")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(store.file.received) { e in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(e.sender.isEmpty ? "(no sender)" : e.sender).font(.headline)
                                Spacer()
                                Text(e.result).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(e.body).font(.callout).lineLimit(4)
                            Text("Received \(e.at.formatted(date: .abbreviated, time: .shortened))" + (e.date.map { ", message date \($0)" } ?? ", no message date"))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .environment(\.layoutDirection, .leftToRight)
                    }
                } header: {
                    HStack {
                        Text("Received from Shortcuts")
                        Spacer()
                        if !store.file.received.isEmpty {
                            Button("Clear list") { store.clearReceivedList() }.font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("hasoub")
            .navigationDestination(for: String.self) { _ in ExportView() }
            .task {
                // Once per launch: an export under way or done opens straight away.
                guard !routed else { return }
                routed = true
                let job = (try? await ChatExport.shared.state())?.job
                let has = await ChatExport.shared.hasMessages()
                if ExportScreen.of(job: job, hasMessages: has) != .setup && path.isEmpty { path = ["export"] }
            }
            .refreshable { store.reload() }
            .sheet(isPresented: $showPair) { PairView().environmentObject(store) }
            .sheet(isPresented: $showGuide) { GuideView() }
            .confirmationDialog("Unpair this phone? Waiting messages stay on the phone.", isPresented: $confirmUnpair, titleVisibility: .visible) {
                Button("Unpair", role: .destructive) { store.unpair() }
            }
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
