import SwiftUI
import HasoubCore

/// Screens filled with invented data, for the pictures the build takes in a simulator
/// (`-demo <screen>`). A release build has none of it.
enum Demo {
    #if DEBUG
    static var screen: String? { UserDefaults.standard.string(forKey: "demo") }
    #else
    static var screen: String? { nil }
    #endif

    static var active: Bool { screen != nil }

    static var step: ExportView.Step? {
        switch screen {
        case "chats": return .chats
        case "dates": return .dates
        case "check": return .check
        case "progress": return .progress
        case "finished": return .finished
        default: return nil
        }
    }

    static var upload: UploadView.Phase? {
        switch screen {
        case "sending": return .sending(150, 320)
        case "sent": return .done(320)
        case "failed": return .failed(.tooManyWaiting)
        default: return nil
        }
    }
}

struct DemoRoot: View {
    @EnvironmentObject var store: CaptureStore
    @State private var path: [Route]?

    var body: some View {
        Group {
            if let path {
                switch Demo.screen {
                case "pair": PairView()
                case "guide": GuideView()
                case "shortcut": ShortcutView()
                case "sending", "sent", "failed": UploadView(request: UploadRequest(id: "demo"))
                default: ContentView(path: path)
                }
            } else {
                Look.ground.ignoresSafeArea()
            }
        }
        .task { path = await seed() }
    }

    private func seed() async -> [Route] {
        #if DEBUG
        store.demo(Pairing(url: URL(string: "https://hasoub.example.com/ingest")!, token: "demo"))
        // These need nothing on disk.
        if ["pair", "guide", "shortcut", "sending", "sent", "failed"].contains(Demo.screen) { return [] }
        let export = ChatExport.shared
        for kept in await export.list() { try? await export.delete(kept.id) }
        try? await export.delete()
        let banks = Language.isArabic ? ["مصرف المثال", "محفظة التجربة", "بطاقة النموذج"]
                                      : ["Example Bank", "Sample Wallet", "Demo Card"]
        let friends = Language.isArabic ? ["صديق", "العائلة"] : ["A friend", "Family"]
        try? await ChatList.shared.receive(friends + banks, now: Date())
        UserDefaults.standard.set(banks.prefix(2).joined(separator: "\n"), forKey: "exportChats")
        let day: TimeInterval = 86_400
        for (age, count) in [(70.0, 42), (35.0, 121), (1.0, 320)] {
            let end = Date().addingTimeInterval(-age * day)
            try? await export.start(wanted: banks, from: end.addingTimeInterval(-300 * day), to: end, now: end)
            for i in 0..<count {
                let chat = banks[i % 7 == 0 ? 2 : i % 3 == 0 ? 1 : 0]
                _ = try? await export.add(ExportMessage(date: end.addingTimeInterval(Double(i - count) * 600),
                                                        chat: chat, text: "message \(i)"))
            }
            // One handed over as the Shortcut does it, so the export does not look empty-handed.
            let at = ISO8601DateFormatter().string(from: end)
            _ = try? await export.add(handedOver: "{\"chat\":\"\(banks[0])\",\"date\":\"\(at)\",\"body\":\"last\"}")
            // Read to the end; the newest one stays part way when its progress is to be shown.
            let part = age == 1 && Demo.screen == "progress"
            _ = try? await export.withJob { job in
                var now = Date()
                for _ in 0..<(part ? 8 : 400) where job.running {
                    let page = job.beginPage(now: now)
                    let count = job.lookedAt == 0 ? 1 : 0
                    _ = job.positions(page: page, count: count, names: count == 1 ? [banks[0]] : [], now: now)
                    _ = job.finishPage(page, now: now)
                    now += 100
                }
            }
        }
        let list = await export.list()
        switch Demo.screen {
        case "chats", "dates", "check", "progress", "finished": return [.export]
        case "exports": return [.exports]
        case "detail": return [.exports, .detail(list.first?.id ?? "")]
        default: return []
        }
        #else
        return []
        #endif
    }
}
