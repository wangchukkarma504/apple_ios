import SwiftUI
import UserNotifications

@main
struct PhoneMCPApp: App {
    @StateObject private var bridge = Bridge.shared
    @Environment(\.scenePhase) private var phase

    init() {
        Notifications.shared.setUp()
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

/// Shows notifications while the app is open, and handles the buttons on approval questions.
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifications()
    static let approval = "approval"
    static let approvalOpeningApp = "approvalOpeningApp"
    private static let allow = "allow"
    private static let refuse = "refuse"

    func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let refuse = UNNotificationAction(identifier: Self.refuse, title: "Don't Allow", options: .destructive)
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.approval, actions: [
                UNNotificationAction(identifier: Self.allow, title: "Allow", options: .authenticationRequired), refuse,
            ], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.approvalOpeningApp, actions: [
                UNNotificationAction(identifier: Self.allow, title: "Allow and open", options: .foreground), refuse,
            ], intentIdentifiers: []),
        ])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let action = response.actionIdentifier
        let id = UUID(uuidString: response.notification.request.identifier)
        Task { @MainActor in
            // A tap on the notification itself only opens the app, which shows the same question
            if let id, action == Self.allow || action == Self.refuse { Bridge.shared.answer(id, action == Self.allow) }
            completionHandler()
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
