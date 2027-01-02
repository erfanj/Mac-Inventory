import AppKit
import Darwin
import InventoryCore

/// The permission an app needs to see everything on a disk. Without it, macOS hides folders such as Mail and
/// asks about others one at a time.
enum FullDiskAccess {
    /// Only apps with the permission can open this.
    private static let protectedFile = "/Library/Application Support/com.apple.TCC/TCC.db"
    /// The same goes for these folders in the home folder.
    private static let protectedFolders = [".Trash", "Library/Safari", "Library/Mail"]

    /// There's no way to ask macOS directly. What tells is whether something can be opened that is off limits without the
    /// permission. Trying also makes macOS add the app to the list in System Settings.
    static var isGranted: Bool {
        #if DEBUG
        // On GitHub's Macs, every app can read this, but most people haven't allowed it yet.
        if UserDefaults.standard.bool(forKey: "pretendsToLackAccess") { return false }
        #endif
        let isOpen = canOpen(protectedFile)
        if isOpen == true { return true }
        // Since macOS 27, Apple wants to keep all apps away from that file. So far, the permission still opens it, but that
        // can change. Since macOS 27.3, people can also allow only some of the folders, and that's not all.
        let others = protectedFolders.compactMap { canOpen(NSHomeDirectory() + "/" + $0) }
        // Without any of them, there's no way to tell. Then it's better not to ask for the permission.
        return others.isEmpty ? isOpen == nil : !others.contains(false)
    }

    /// Nil if it doesn't exist.
    private static func canOpen(_ path: String) -> Bool? {
        let descriptor = Darwin.open(path, O_RDONLY)
        if descriptor >= 0 {
            close(descriptor)
            return true
        }
        return errno == EPERM ? false : nil
    }

    /// Opens the list of apps with the permission in System Settings.
    @MainActor static func openSettings() {
        let isFirstTime = build != buildOnList
        buildOnList = build
        Task {
            if isFirstTime { await inBackground { startAnew() } }
            // Since macOS 27.3, no link leads to the list any more. But this one still opens the page that it's on.
            let pane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
            if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
            if AccessGuide.isNeeded, await inBackground({ !isGranted }) { AccessGuide.show() }
        }
    }

    // MARK: After an update

    /// Whether there was an earlier version of the app on this Mac, so that the switch in System Settings can still be that
    /// one's. Has to be asked at launch, because the app's settings are only empty before anyone has used it.
    ///
    /// As long as Apple doesn't know the app, macOS takes each new version for another app. But it keeps the switch of the
    /// one before. It can be on although it doesn't count any more, and turning it off and on again doesn't help.
    @MainActor static let isAfterUpdate: Bool = {
        let settings = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
        if settings?.isEmpty ?? true { buildOnList = build }
        return build != buildOnList
    }()

    /// The build of the app that the switch in System Settings is for. Nil if that's not known.
    private static var buildOnList: Int? {
        get { UserDefaults.standard.object(forKey: "fullDiskAccessBuild") as? Int }
        set { UserDefaults.standard.set(newValue, forKey: "fullDiskAccessBuild") }
    }

    /// Every build has its own time. In whole seconds, it stays the same when it's saved and copied.
    private static let build: Int? = {
        let values = try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate.map { Int($0.timeIntervalSince1970) }
    }()

    /// Makes macOS forget the switch of an earlier version, and put this one on the list. It's off then.
    private static func startAnew() {
        guard !isGranted, let app = Bundle.main.bundleIdentifier else { return }
        run("/usr/bin/tccutil", "reset", "SystemPolicyAllFiles", app)
        // An app gets on the list by trying. But macOS may remember what it has told this process. So another one tries as
        // well, which counts for the app, too.
        _ = canOpen(protectedFile)
        run("/usr/bin/head", "-c", "1", protectedFile)
    }

    /// Waits until a tool has done its work, but not for ever.
    private static func run(_ tool: String, _ arguments: String...) {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let end = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in end.signal() }
        do { try process.run() } catch { return }
        _ = end.wait(timeout: .now() + 5)
    }
}
