import SwiftUI

@main
struct MacInventoryApp: App {
    var body: some Scene {
        WindowGroup {
            MainWindow()
        }
        .defaultSize(width: 1240, height: 800)
        .restorationBehavior(.disabled)
        .commands { AppCommands() }

        Settings { SettingsView() }
    }
}
