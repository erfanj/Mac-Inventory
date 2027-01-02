import SwiftUI

@main
struct MacInventoryApp: App {
    @NSApplicationDelegateAdaptor private var finderService: FinderService

    var body: some Scene {
        WindowGroup {
            MainWindow()
        }
        .defaultSize(width: 1240, height: 800)
        // Windows would come back without their scans, and in the standard size, which can be too wide for the screen. Like
        // this, there's one window, in the size and the place that the last one had.
        .restorationBehavior(.disabled)
        .commands { AppCommands() }

        Settings { SettingsView() }
    }
}
