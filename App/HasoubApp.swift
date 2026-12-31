import SwiftUI
import UserNotifications
import HasoubCore

@main
struct HasoubApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = CaptureStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if Demo.active { DemoRoot() } else { ContentView() }
            }
            .environmentObject(store)
            .environment(\.locale, Language.locale)
            .environment(\.calendar, Language.calendar)
            // The look has one set of colours.
            .preferredColorScheme(.light)
            .tint(Look.title)
        }
        .onChange(of: scenePhase) { _, phase in
            // Intents may have run while the app was in the background: show their results.
            if phase == .active { store.reload() }
        }
    }
}

/// While the app is open, page notifications go to the notification list only: no banner, no sound.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Also runs when iOS starts the app for a Shortcut action. A lock voids the current run of
        // an export; the unlock starts reading again, if hasoub is still in memory then.
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
                           object: nil, queue: nil) { _ in
            Task { await ExportLock.locked() }
        }
        center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                           object: nil, queue: nil) { _ in
            Task { await ExportLock.unlocked() }
        }
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.list]
    }
}
