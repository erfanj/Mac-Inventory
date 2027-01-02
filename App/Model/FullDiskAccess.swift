import AppKit
import Darwin

/// The permission an app needs to see everything on a disk. Without it, macOS hides folders such as Mail and
/// asks about others one at a time.
enum FullDiskAccess {
    /// There's no way to ask macOS directly. What tells is whether a file can be opened that is off limits without
    /// the permission. Trying also makes macOS add the app to the list in System Settings.
    static var isGranted: Bool {
        #if DEBUG
        // On GitHub's Macs, every app can read this, but most people haven't allowed it yet.
        if UserDefaults.standard.bool(forKey: "pretendsToLackAccess") { return false }
        #endif
        // The one in the home folder can be missing since macOS 27.
        for folder in ["", NSHomeDirectory()] {
            let descriptor = Darwin.open(folder + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
            if descriptor >= 0 {
                close(descriptor)
                return true
            }
            if errno == EPERM { return false }
        }
        return true  // There's no way to tell, so better don't ask for it.
    }

    @MainActor static func openSettings() {
        let pane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }
}
