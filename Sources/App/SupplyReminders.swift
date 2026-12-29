import UIKit
import UserNotifications

// Reminders about supplies. The phone shows these by itself, with no server or developer account.
// They only say how many, never which items, because they wait on the phone until they go off.
@MainActor enum SupplyReminders {
    private static let shopping = "supplies-shopping"
    private static let center = UNUserNotificationCenter.current()

    // Asks the first time. False means notifications are turned off for this app in iPhone Settings.
    static func allow() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func clear() {
        center.removeAllPendingNotificationRequests()
    }

    // Replaces every reminder, so they match the inventory as it is now.
    // dates: the day each item goes bad.
    static func set(low: Int, dates: [Date]) async {
        clear()
        if low > 0 {
            // Sundays at 6 PM, until nothing is low
            await add(shopping, "Shopping list", "\(low) item\(low == 1 ? " is" : "s are") running low. Tap to see your list.",
                      DateComponents(hour: 18, weekday: 1), repeats: true)
        }
        let calendar = Calendar.current
        let days = Dictionary(grouping: dates) { calendar.startOfDay(for: $0) }
        // iOS keeps 64 at most, so the soonest ones go first.
        for (day, items) in days.sorted(by: { $0.key < $1.key }).prefix(30) {
            let count = items.count
            for (before, when) in [(14, "in 2 weeks"), (0, "today")] {
                guard !Task.isCancelled else { return }
                guard let date = calendar.date(byAdding: .day, value: -before, to: day),
                      let time = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: date), time > Date() else { continue }
                let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: time)
                await add("supplies-\(before)-\(Int(day.timeIntervalSince1970))", "Check your supplies",
                          "\(count) item\(count == 1 ? " goes" : "s go") bad \(when). Tap to see which.", parts, repeats: false)
            }
        }
    }

    private static func add(_ id: String, _ title: String, _ text: String, _ time: DateComponents, repeats: Bool) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: repeats)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}

// Opens the inventory when you tap a reminder.
final class ReminderTaps: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = ReminderTaps()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler done: @escaping () -> Void
    ) {
        // iOS calls this on the main thread.
        MainActor.assumeIsolated { ShortcutRequests.shared.openInventory = true }
        done()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler show: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        show([.banner, .sound])
    }
}
