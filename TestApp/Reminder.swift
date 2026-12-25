import Foundation
import UserNotifications

enum Reminder {
    /// Asks for permission if needed, schedules a local notification, and returns a message to show.
    static func schedule(after seconds: TimeInterval) async -> String {
        let center = UNUserNotificationCenter.current()

        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                return "Notifications are off. Turn them on in Settings > Notifications."
            }

            let content = UNMutableNotificationContent()
            content.title = "Test App"
            content.body = "Your reminder works!"
            content.sound = .default

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
            let request = UNNotificationRequest(identifier: "reminder", content: content, trigger: trigger)
            try await center.add(request)

            return "Reminder set for \(Int(seconds)) seconds from now. You can lock the phone."
        } catch {
            return "Couldn't set the reminder: \(error.localizedDescription)"
        }
    }
}
