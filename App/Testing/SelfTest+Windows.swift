#if DEBUG
import AppKit
import InventoryCore

/// People don't only open one folder at a time.
extension SelfTest {
    /// Opens several folders at once, in every way there is. Each of them has to get a window of its own.
    ///
    /// The app can have been opened together with some folders already. Then `--opened` has their names, with commas
    /// between them.
    func testWindows() async throws {
        let names = (1...20).map { "Folder \($0)" }
        let places = names.map { folder.appending(path: $0, directoryHint: .isDirectory) }
        for place in places {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 20_000).write(to: place.appending(path: "File"))
        }

        /// All windows that someone can see or get to. Some people have macOS show them as tabs.
        var windows: [NSWindow] {
            NSApp.windows.filter { window in
                window.canBecomeMain && (window.isVisible || window.tabbedWindows?.contains(where: \.isVisible) == true)
            }
        }
        /// The maps of all windows, without keeping them.
        var maps: [() -> TreemapNSView?] = []
        /// What the windows show, once their scans are done.
        var titles: [String] { windows.map { $0.subtitle == "Scanning…" ? "a scan" : $0.title }.sorted() }
        func expect(_ names: some Sequence<String>, _ situation: String) async throws {
            let (names, end) = (names.sorted(), ContinuousClock.now + .seconds(60))
            while titles != names, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
            // There could be another window a moment later.
            try await Task.sleep(for: .milliseconds(700))
            guard titles == names else {
                throw Failure("\(situation): The windows show \(titles), and that should be \(names).")
            }
            print("  \(situation): right")
        }
        func act(_ activity: String) { Watchdog.note(activity) }
        /// Like Finder, if several things are dropped on the app's icon.
        func open(_ places: some Sequence<URL>) {
            NSWorkspace.shared.open(
                Array(places), withApplicationAt: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
        func openNewWindow() async throws {
            try await Self.openNewWindow()
            try await expect(["Mac Inventory"], "a new window")
        }
        func closeAll() async throws {
            for window in windows {
                if let map = Monkey.view(TreemapNSView.self, in: window.contentView) { maps.append { [weak map] in map } }
                window.performClose(nil)
            }
            try await Self.wait("the windows to close") { windows.isEmpty }
        }
        /// Shows whether something is left of windows that were closed.
        func describeMemory(_ situation: String) {
            let kept = maps.count { $0() != nil }
            print("  memory \(situation): \(Self.memory), \(kept) of \(maps.count) maps are still there")
        }

        let opened = Self.value(of: "--opened")?.split(separator: ",").map(String.init) ?? []
        try await expect(opened.isEmpty ? ["Mac Inventory"] : opened, "at the start")
        act("drop three folders on a window")
        browser.open(anyOf: Array(places[0..<3]))
        try await expect(opened.dropFirst() + names[0..<3], "dropped on a window")
        let saved = folder.appending(path: "Saved.inventory")
        guard let tree = browser.tree else { throw Failure("There’s nothing to save.") }
        try SavedScan(tree: tree, details: .init(name: "Saved scan", date: .now)).write(to: saved)
        try await closeAll()
        act("open a saved scan and a folder")
        open([saved, places[3]])
        try await expect(["Saved scan", names[3]], "a saved scan and a folder")
        try await closeAll()
        act("open three folders without a window")
        open(places[3..<6])
        try await expect(names[3..<6], "without a window")
        act("open two folders")
        open(places[6..<8])
        try await expect(names[3..<8], "next to other windows")
        try await closeAll()

        act("open two folders with a window in the Dock")
        try await openNewWindow()
        try window.miniaturize(nil)
        try await Self.wait("the window to go into the Dock") { windows.isEmpty }
        open(places[3..<5])
        try await expect(names[3..<5], "with a window in the Dock")
        try await closeAll()

        act("open two folders with a window that’s still free")
        try await openNewWindow()
        open(places[3..<5])
        try await expect(names[3..<5], "with a window that’s still free")

        act("open two folders, one right after the other")
        for place in places[5..<7] { open([place]) }
        try await expect(names[3..<7], "one right after the other")

        act("open too many folders")
        open(places[7..<20])
        try await Self.answer("Cancel")
        try await expect(names[3..<8], "too many")
        open(places[8..<20])
        try await Self.answer("Open")
        try await expect(names[3..<20], "a lot of them")
        describeMemory("with \(windows.count) windows")
        act("close all windows")
        try await closeAll()
        try await Task.sleep(for: .seconds(1))
        describeMemory("without windows")

        // What's in a window has to stay there until someone closes it, wherever the window goes.
        act("show four windows as tabs")
        open(places[0..<4])
        try await expect(names[0..<4], "four windows")
        windows.first?.mergeAllWindows(nil)
        try await Self.wait("the tabs") { windows.allSatisfy { $0.tabbedWindows?.count == 4 } }
        for window in windows {
            window.tabGroup?.selectedWindow = window
            try await Task.sleep(for: .milliseconds(200))
        }
        try await expect(names[0..<4], "as tabs")
        act("move a tab to a window of its own")
        let tab = windows.first
        tab?.moveTabToNewWindow(nil)
        try await Self.wait("the window") { tab?.tabbedWindows == nil }
        try await expect(names[0..<4], "a tab in a window of its own")
        act("open another tab")
        // That's what the button next to the tabs does.
        NSApp.sendAction(#selector(NSResponder.newWindowForTab), to: nil, from: nil)
        try await expect(["Mac Inventory"] + names[0..<4], "another tab")
        windows.first { $0.title == "Mac Inventory" }?.performClose(nil)
        try await expect(names[0..<4], "without the other tab")
        act("fill the screen")
        let large = try window
        large.toggleFullScreen(nil)
        try await Self.wait("the full screen") { large.styleMask.contains(.fullScreen) }
        // While it's still moving, macOS would ignore the next one.
        try await Task.sleep(for: .seconds(3))
        large.toggleFullScreen(nil)
        try await Self.wait("the window") { !large.styleMask.contains(.fullScreen) }
        try await expect(names[0..<4], "on the full screen for a while")
        act("hide the app")
        NSApp.hide(nil)
        try await Self.wait("the app to hide") { NSApp.isHidden }
        try await Task.sleep(for: .seconds(1))
        NSApp.unhideWithoutActivation()
        try await expect(names[0..<4], "hidden for a while")
        act("put all windows into the Dock")
        let all = windows
        for window in all { window.miniaturize(nil) }
        try await Self.wait("the windows to go into the Dock") { windows.isEmpty }
        try await Task.sleep(for: .seconds(1))
        for window in all { window.deminiaturize(nil) }
        try await expect(names[0..<4], "in the Dock for a while")
        try await closeAll()

        act("open and close windows again and again")
        for _ in 0..<4 {
            open(places[0..<6])
            try await expect(names[0..<6], "once more")
            try await closeAll()
            try await Task.sleep(for: .seconds(1))
            describeMemory("without them")
        }
    }

    /// The place where `leaveWindows` leaves the window, and where `returnToWindow` has to find it.
    private var place: NSRect {
        let room = NSScreen.screens.first?.visibleFrame ?? .zero
        return NSRect(x: room.minX + 50, y: room.minY + 30, width: 900, height: 600)
    }

    /// Opens another window, puts that one somewhere, and quits. The place of the window in front is the one that counts.
    func leaveWindows() async throws {
        let first = try window
        try await Self.openNewWindow()
        try await Self.wait("the new window to be in front") { NSApp.mainWindow.map { $0 != first } ?? false }
        NSApp.mainWindow?.setFrame(place, display: true)
        try await Task.sleep(for: .seconds(1))
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [folder] _ in
            // The app doesn't end here, because macOS still writes down which windows there are.
            try? FileManager.default.removeItem(at: folder)
            print("passed")
        }
        NSApp.terminate(nil)
        try await Task.sleep(for: .seconds(10))
        throw Failure("The app doesn’t quit.")
    }

    /// The next time that someone opens the app, there should be one window, as large as they left it.
    func returnToWindow() async throws {
        try await Task.sleep(for: .seconds(1))
        let frames = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain }.map(\.frame)
        guard frames == [place] else { throw Failure("The windows are at \(frames), and not at \(place).") }
    }
}
#endif
