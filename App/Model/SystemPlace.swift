import AppKit
import InventoryCore

/// Places outside of this app where people can do something about the space on their disk.
enum SystemPlace {
    case storageSettings, timeMachineSettings, docker, xcode, trash

    /// Nil if it's an app that isn't there. Asks the disk, which can take a while.
    var url: URL? {
        switch self {
        case .storageSettings: URL(string: "x-apple.systempreferences:com.apple.settings.Storage")
        case .timeMachineSettings: URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension")
        case .docker: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.docker.docker")
        case .xcode: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode")
        // Finder shows everything that's in the Trash then, also what was on other disks.
        case .trash: URL(filePath: NSHomeDirectory() + "/.Trash", directoryHint: .isDirectory)
        }
    }

    @MainActor func open() {
        Task {
            if let url = await inBackground({ url }) { NSWorkspace.shared.open(url) }
        }
    }
}
