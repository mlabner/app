import SwiftUI
import UserNotifications

@main
struct EstheticsAdminApp: App {
    // Nothing stays on the phone except the token in the Keychain. This clears what older versions
    // left, plus anything iOS put in the temporary folder, like camera photos.
    init() {
        // Every time in the app is the time at your business, even when you travel.
        setenv("TZ", "America/Los_Angeles", 1)
        NSTimeZone.resetSystemTimeZone()
        if let tacoma = TimeZone(identifier: "America/Los_Angeles") { NSTimeZone.default = tacoma }

        let files = FileManager.default
        if let id = Bundle.main.bundleIdentifier {
            try? files.removeItem(at: .cachesDirectory.appending(path: id))
        }
        let exports = (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in exports { try? files.removeItem(at: file) }

        let old = UserDefaults.standard
        if old.data(forKey: OldReceipts.key) != nil {
            // App switcher pictures from before the app covered itself
            try? files.removeItem(at: .libraryDirectory.appending(path: "SplashBoard/Snapshots"))
        }
        if let address = old.string(forKey: "workerBaseURL") {
            KeychainStore.address = address
            // Only once the Keychain really has it
            if address.isEmpty || KeychainStore.address == address { old.removeObject(forKey: "workerBaseURL") }
        }
        for key in old.dictionaryRepresentation().keys where key.hasPrefix("shortcut-com.stripe") { old.removeObject(forKey: key) }
        PrivacyCover.shared.start()
        UNUserNotificationCenter.current().delegate = ReminderTaps.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.timeZone, TimeZone(identifier: "America/Los_Angeles") ?? .current)
        }
    }
}
