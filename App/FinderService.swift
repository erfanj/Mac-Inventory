import AppKit

/// Adds a command to the menu that Finder shows for folders and disks.
@MainActor
final class FinderService: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.servicesProvider = self }

    /// Called by macOS. The name has to match `NSMessage` in Info.plist.
    @objc func scanFolder(
        _ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        guard let folder = pasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL else { return }
        // From here on, it's the same as dropping the folder on the app's icon.
        NSWorkspace.shared.open(
            [folder], withApplicationAt: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
    }
}
