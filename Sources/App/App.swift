import SwiftUI

@main
struct EstheticsAdminApp: App {
    // Clears copies older versions saved, and any exports left over from last time.
    init() {
        let files = FileManager.default
        if let id = Bundle.main.bundleIdentifier {
            try? files.removeItem(at: .cachesDirectory.appending(path: id))
        }
        let exports = (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in exports { try? files.removeItem(at: file) }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
