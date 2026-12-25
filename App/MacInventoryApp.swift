import SwiftUI

@main
struct MacInventoryApp: App {
    @NSApplicationDelegateAdaptor private var finderService: FinderService

    var body: some Scene {
        WindowGroup {
            MainWindow()
        }
        .defaultSize(width: 1240, height: 800)
        .commands { AppCommands() }

        Settings { SettingsView() }
    }
}
