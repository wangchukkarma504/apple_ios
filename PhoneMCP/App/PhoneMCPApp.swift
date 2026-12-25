import SwiftUI
import UserNotifications

@main
struct PhoneMCPApp: App {
    @StateObject private var bridge = Bridge()
    @Environment(\.scenePhase) private var phase

    init() {
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(bridge)
        }
        .onChange(of: phase, initial: true) { _, phase in
            switch phase {
            case .active: bridge.becameActive()
            case .background: bridge.wentToBackground()
            default: break
            }
        }
    }
}

/// iOS hides notifications while the app is open unless a delegate asks to show them.
private final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
