// Temporary: goes into the app for an experiment, to find out who changes the size of a window that macOS brings back.
import AppKit

@MainActor
final class WindowLog: NSObject {
    static let shared = WindowLog()
    /// The last character of the bundle identifier says which fix to try.
    static let fix = Int(String(Bundle.main.bundleIdentifier?.last ?? "0")) ?? 0
    private let start = ContinuousClock.now
    private var traces = 0

    static func prepare() {
        if fix == 5 { UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true]) }
    }

    static var defaultSize: CGSize {
        let size = CGSize(width: 1240, height: 800)
        guard fix == 4 || fix == 7, let room = NSScreen.main?.visibleFrame.size else { return size }
        return CGSize(width: min(size.width, room.width), height: min(size.height, room.height))
    }

    func begin() {
        write("== start, fix \(Self.fix), \(ProcessInfo.processInfo.operatingSystemVersionString)")
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix("NSWindow Frame") {
            write("   saved: \(key) = \(value)")
        }
        describe("will finish launching")
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(windowsAreBack), name: NSApplication.didFinishRestoringWindowsNotification, object: nil)
        center.addObserver(
            self, selector: #selector(appIsReady), name: NSApplication.didFinishLaunchingNotification, object: nil)
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            center.addObserver(self, selector: #selector(windowChanged), name: name, object: nil)
        }
        for delay in [50, 300, 1000, 2500] {
            Task {
                try? await Task.sleep(for: .milliseconds(delay))
                self.describe("after \(delay) ms")
            }
        }
    }

    @objc private func windowsAreBack() {
        describe("did restore")
        if Self.fix == 1 { useSavedFrames() }
        if Self.fix == 3 { RunLoop.main.perform { MainActor.assumeIsolated { self.useSavedFrames() } } }
    }

    @objc private func appIsReady() {
        describe("did finish launching")
        if Self.fix == 2 { useSavedFrames() }
    }

    @objc private func windowChanged(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window.canBecomeMain else { return }
        write("\(time) \(notification.name.rawValue) \(window.windowNumber): \(window.frame)")
        traces += 1
        guard traces <= 8 else { return }
        for line in Thread.callStackSymbols.dropFirst(6).prefix(26) {
            write("      " + line.split(separator: " ", omittingEmptySubsequences: true).dropFirst().filter { !$0.hasPrefix("0x") }.joined(separator: " "))
        }
    }

    /// Called for each window as soon as the app's content is in it.
    func adopt(_ window: NSWindow) {
        write("\(time) content is in window \(window.windowNumber): \(window.frame), autosave '\(window.frameAutosaveName)'")
        if Self.fix == 6 || Self.fix == 7 { window.isRestorable = false }
    }

    private func useSavedFrames() {
        for window in NSApp.windows where window.canBecomeMain && !window.frameAutosaveName.isEmpty {
            let isDone = window.setFrameUsingName(window.frameAutosaveName)
            write("\(time) use the saved frame: \(isDone), \(window.frame)")
        }
    }

    private var time: String { "\(start.duration(to: .now).formatted(.units(allowed: [.milliseconds])))" }

    private func describe(_ moment: String) {
        write("\(time) \(moment): \(NSApp.windows.count) windows")
        for window in NSApp.windows {
            let restorer = window.restorationClass.map { "\($0)" } ?? "none"
            write(
                "   \(window.windowNumber) \(type(of: window)) '\(window.identifier?.rawValue ?? "")' autosave "
                    + "'\(window.frameAutosaveName)' frame \(window.frame) visible \(window.isVisible) restorable "
                    + "\(window.isRestorable) by \(restorer)")
        }
    }

    private func write(_ line: String) {
        let file = "/tmp/windows-\(Self.fix).log"
        if !FileManager.default.fileExists(atPath: file) { FileManager.default.createFile(atPath: file, contents: nil) }
        guard let handle = FileHandle(forWritingAtPath: file) else { return }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((line + "\n").utf8))
        try? handle.close()
    }
}
