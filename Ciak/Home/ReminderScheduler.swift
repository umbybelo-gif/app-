import Foundation
import UserNotifications

/// Avvisi locali: li programma il telefono, senza passare da internet.
enum ReminderScheduler {
    private static let prefix = "ciak-"

    /// Chiede il permesso la prima volta che un avviso serve davvero.
    static func refresh(_ library: LibraryFile) async {
        let center = UNUserNotificationCenter.current()
        let reminders = Reminder.upcoming(library)
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard !reminders.isEmpty,
              (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }

        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: prefix + reminder.id, content: content, trigger: trigger))
        }
    }
}
