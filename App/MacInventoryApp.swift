import SwiftUI

@main
struct MacInventoryApp: App {
    @NSApplicationDelegateAdaptor private var finderService: FinderService

    init() {
        _ = FullDiskAccess.isAfterUpdate
        // After a restart of the Mac, macOS wants to bring all windows back. SwiftUI gives them the size of new ones then, so
        // they can stick out of a small screen, and forgets how large they were. Their scans are gone anyway. Without that,
        // there's one window, in the place and the size of the last one.
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
    }

    var body: some Scene {
        WindowGroup {
            MainWindow()
        }
        .defaultSize(width: 1240, height: 800)
        .commands { AppCommands() }

        Settings { SettingsView() }
    }
}
