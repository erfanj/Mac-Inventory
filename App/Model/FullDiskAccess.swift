import AppKit
import Darwin

/// The permission an app needs to see everything on a disk. Without it, macOS hides folders such as Mail and
/// asks about others one at a time.
enum FullDiskAccess {
    /// There's no way to ask macOS directly. What tells is whether a file can be opened that is off limits without
    /// the permission. Trying also makes macOS add the app to the list in System Settings.
    static var isGranted: Bool {
        let path = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        let descriptor = Darwin.open(path, O_RDONLY)
        guard descriptor >= 0 else { return errno != EPERM }
        close(descriptor)
        return true
    }

    @MainActor static func openSettings() {
        let pane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }
}
