#if DEBUG
import AppKit
import InventoryCore

extension SelfTest {
    /// Gets pictures of what people see, because that's different on each version of macOS. Needs the folders from
    /// `Scripts/make-demo-folder.swift`:
    ///
    ///     --self-test pictures --demo "/Users/Shared/Mac Inventory Demo" --pictures ~/Desktop
    ///
    /// The app may not record the screen, so `Scripts/self-test.sh` takes them: it waits for lines such as "picture 42 start",
    /// and then puts a picture of window 42 into the file "start.png".
    func takePictures() async throws {
        guard let demo = Self.value(of: "--demo"), let place = Self.value(of: "--pictures") else {
            throw Failure("Where are the files, and where should the pictures go?")
        }
        let pictures = URL(filePath: place, directoryHint: .isDirectory)
        let window = try window
        browser.options = ViewOptions()
        // Like a new window, if the screen is large enough.
        let room = window.screen?.visibleFrame.size ?? NSSize(width: 1100, height: 720)
        window.setContentSize(NSSize(width: min(1240, room.width), height: min(800, room.height)))
        window.center()
        func take(_ name: String, of window: NSWindow) async throws {
            try await Task.sleep(for: .milliseconds(900))
            let picture = pictures.appending(path: "\(name).png").filePath
            try? FileManager.default.removeItem(atPath: picture)
            print("picture \(window.windowNumber) \(name)")
            try await Self.wait("the picture “\(name)”") { FileManager.default.fileExists(atPath: picture) }
        }

        try await take("start", of: window)
        // That's what nearly everyone sees first.
        UserDefaults.standard.register(defaults: ["pretendsToLackAccess": true])
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try await take("start without access", of: window)
        let size = window.frame.size
        window.setContentSize(NSSize(width: 860, height: 540))
        try await take("start small", of: window)
        window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
        window.center()
        Inspector.show(.legend)
        browser.open(URL(filePath: demo))
        try await Self.wait("the scan") { browser.canSave && !browser.isScanning && browser.legend != nil }
        try await take("kinds", of: window)
        browser.searchText = "mo"
        try await Self.wait("the search") { browser.matches?.items.isEmpty == false }
        browser.select(browser.matches?.items.first)
        // Only the list with the focus has a blue selection. SwiftUI doesn't say which of its views that is.
        let results = Monkey.view(NSTableView.self, in: window.contentView) { !"\(type(of: $0))".hasPrefix("OutlineView") }
        window.makeFirstResponder(results)
        try await take("search", of: window)
        browser.searchText = ""
        browser.select(nil)
        // Many people have a MacBook, and next to it a display with fewer pixels.
        if let other = NSScreen.screens.first(where: { $0.backingScaleFactor != window.backingScaleFactor }) {
            let (place, room) = (window.frame, other.visibleFrame)
            let size = NSSize(width: min(place.width, room.width), height: min(place.height, room.height))
            window.setFrame(NSRect(origin: room.origin, size: size), display: true)
            try await take("other display", of: window)
            window.setFrame(place, display: true)
            try await take("back again", of: window)
        }
        browser.options.coloring = .modified
        try await take("ages", of: window)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await take("ages dark", of: window)
        // By then, the map has freed what it needs for drawing.
        print("  memory: \(Self.memory)")
        try await Task.sleep(for: .seconds(11))
        print("  memory after a while: \(Self.memory)")
        browser.options.coloring = .kind
        try await take("kinds dark", of: window)
        NSApp.appearance = nil
        Inspector.show(.largest)
        try await waitForIcons(of: Array(browser.largestFiles.prefix(15)))
        try await take("largest", of: window)
        Inspector.show(.info)
        try await take("info", of: window)
        browser.select(browser.largestFiles.first)
        try await take("info about a file", of: window)
        browser.collect(Array(browser.largestFiles.prefix(6)))
        try await take("collected", of: window)
        browser.emptyCollected()

        UserDefaults.standard.register(defaults: ["homeFolder": DiskScanner.canonicalPath(demo + " Home")])
        browser.open(URL(filePath: demo + " Home"))
        try await Self.wait("another scan") {
            browser.canSave && !browser.isScanning && browser.suggestions?.isEmpty == false
        }
        Inspector.show(.suggestions)
        try await take("suggestions", of: window)
        window.setContentSize(NSSize(width: 860, height: 540))
        try await take("small", of: window)

        // There's no other way to open this from here.
        if let menu = NSApp.mainMenu?.items.first?.submenu,
            let item = menu.items.firstIndex(where: { $0.keyEquivalent == "," })
        {
            menu.performActionForItem(at: item)
            try await Self.wait("the settings") { NSApp.windows.contains { $0.isVisible && $0 != window && $0.canBecomeKey } }
            if let settings = NSApp.windows.first(where: { $0.isVisible && $0 != window && $0.canBecomeKey }) {
                try await take("settings", of: settings)
            }
        }
    }

    /// The first time that an icon is needed, macOS has to draw it. That takes a while on GitHub's Macs.
    private func waitForIcons(of items: [NodeID]) async throws {
        guard let tree = browser.tree else { throw Failure("There’s no scan.") }
        let window = try window
        let isDark = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let look = FileIcons.Look(size: 24, scale: window.backingScaleFactor, isDark: isDark)
        let start = ContinuousClock.now
        try await Self.wait("the icons") {
            items.allSatisfy { FileIcons.best(of: FileIcons.sources(for: $0, in: tree), look: look).missing.isEmpty }
        }
        print("  The icons were there after \(ContinuousClock.now - start).")
    }
}
#endif
