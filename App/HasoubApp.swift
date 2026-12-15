import SwiftUI

@main
struct HasoubApp: App {
    @StateObject private var store = CaptureStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
        }
        .onChange(of: scenePhase) { _, phase in
            // Intents may have run while the app was in the background: show their results.
            if phase == .active { store.reload() }
        }
    }
}
