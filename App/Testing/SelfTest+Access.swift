#if DEBUG
import AppKit

/// As long as Apple doesn't know the app, macOS only gives Full Disk Access to the version that people have allowed it for.
extension SelfTest {
    /// Says whether the app believes that it has Full Disk Access, and that it's an update. With `--open-settings`, it also
    /// opens System Settings, as people do to allow it. `Scripts/self-test.sh` has put a switch for another version on the
    /// list there, and looks at what has become of it.
    func testAccess() async throws {
        print("  Full Disk Access is \(FullDiskAccess.isGranted ? "on" : "off").")
        print("  This is \(FullDiskAccess.isAfterUpdate ? "an update" : "the first version").")
        guard Self.value(of: "--open-settings") != nil else { return }

        var settings: [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences")
        }
        for app in settings { app.terminate() }
        try await Self.wait("System Settings to quit") { settings.isEmpty }

        Watchdog.note("open System Settings")
        FullDiskAccess.openSettings()
        try await Self.wait("System Settings") { settings.contains(where: \.isFinishedLaunching) }
    }
}
#endif
