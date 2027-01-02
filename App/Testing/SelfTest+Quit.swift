#if DEBUG
import AppKit
import InventoryCore

/// Some people quit the app as soon as they've clicked on something.
extension SelfTest {
    /// Quits while the app is still writing files and moving others to the Trash. All of that has to happen first. If
    /// something goes wrong, people have to get to know about it.
    ///
    /// Someone presses ⌘Q, or with `--for restart`, the Mac is about to restart.
    func testQuitting() async throws {
        if Self.value(of: "--impatient") != nil { return try await quitAnyway() }
        func fail() {
            browser.write(to: folder.appending(path: "Failed.csv")) {
                Thread.sleep(forTimeInterval: 1)
                throw CocoaError(.fileWriteOutOfSpace)
            }
        }

        Watchdog.note("quit although something goes wrong")
        fail()
        quit()
        try await Self.wait("the app to wait") { isWaiting }
        // Some people press the keys again if nothing seems to happen.
        if !isRestart { quit() }
        try await Self.answer("OK")
        try await Self.wait("the app to go on") { !isWaiting }
        print("  quit although something goes wrong: right")

        Watchdog.note("close the window although something goes wrong")
        fail()
        try window.performClose(nil)
        try await Self.answer("OK")
        try await Task.sleep(for: .seconds(1))
        guard !NSApp.windows.contains(where: \.isVisible) else { throw Failure("The message has opened a window.") }
        print("  close the window although something goes wrong: right")

        Watchdog.note("quit while there's a lot to do")
        try await quitInAHurry(with: try await Self.openNewWindow())
        try await Task.sleep(for: .seconds(60))
        throw Failure("The app doesn’t quit.")
    }

    private var isRestart: Bool { Self.value(of: "--for") == "restart" }

    private func quit() {
        guard isRestart else { return pressCommandQ() }
        // That only returns once there's an answer, so it can't be part of the test itself.
        RunLoop.main.perform { MainActor.assumeIsolated { Self.announceRestart() } }
    }

    private func pressCommandQ() {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: "q",
            charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12)
        if let event { NSApp.postEvent(event, atStart: false) }
    }

    /// Asks the app to quit like the system does.
    private static func announceRestart() {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEQuitApplication),
            targetDescriptor: .currentProcess(), returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setAttribute(NSAppleEventDescriptor(enumCode: OSType(kAERestart)), forKeyword: AEKeyword(kAEQuitReason))
        _ = try? event.sendEvent(options: .noReply, timeout: 10)
    }

    /// Whether the app will quit as soon as it can, and only the system waits for that.
    private var isWaiting: Bool { Quitting.shared.isWanted && isInTheWay == isRestart }

    /// While macOS waits for an answer, nobody can choose anything in the menus.
    private var isInTheWay: Bool { RunLoop.main.currentMode == .modalPanel }

    /// Quits in the middle of a scan, while a file never gets done. Whoever asks twice doesn't want to wait for that. The
    /// first time, it can also be the Mac that wants to restart, and can't because of that file.
    private func quitAnyway() async throws {
        Watchdog.note("quit in the middle of a scan")
        browser.open(URL(filePath: "/"))
        try await Self.wait("the scan to start") { browser.isScanning && browser.tree != nil }
        browser.write(to: folder.appending(path: "Stuck.csv")) { DispatchSemaphore(value: 0).wait() }
        Quitting.shared.patience = .seconds(3)
        quit()
        try await Self.wait("the app to wait") { isWaiting }
        try await Task.sleep(for: .seconds(4))
        guard Quitting.shared.isWanted, !isInTheWay else { throw Failure("The app doesn’t wait for the file.") }
        print("  wait for a file in the middle of a scan: right")
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [folder] _ in
            try? FileManager.default.removeItem(at: folder)
            Self.end(0, "passed")
        }
        pressCommandQ()
        try await Task.sleep(for: .seconds(10))
        throw Failure("The app doesn’t quit.")
    }

    private func quitInAHurry(with browser: Browser) async throws {
        let place = folder.appending(path: "Things", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for number in 1...300 { try Data(repeating: 1, count: 5000).write(to: place.appending(path: "\(number)")) }
        browser.open(place)
        try await Self.wait("the scan") { browser.canSave && !browser.isScanning }
        guard let tree = browser.tree else { return }
        let files = ["Slow.csv", "Fast.csv"].map { folder.appending(path: $0) }
        for (file, seconds) in zip(files, [3.0, 1]) {
            browser.write(to: file) {
                Thread.sleep(forTimeInterval: seconds)
                try Data("complete".utf8).write(to: file)
            }
        }
        browser.moveToTrash(tree.children(of: .root).map(tree.scannedItem), treeRevision: browser.treeRevision)
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [folder] _ in
            let missing = files.filter { !FileManager.default.fileExists(atPath: $0.filePath) }.map(\.lastPathComponent)
            let left = (try? FileManager.default.contentsOfDirectory(atPath: place.filePath))?.count ?? 0
            try? FileManager.default.removeItem(at: folder)
            guard missing.isEmpty, left == 0 else {
                Self.end(1, "failed: It quit without writing \(missing), and \(left) files aren’t in the Trash.")
            }
            Self.end(0, "passed")
        }

        // A server doesn't answer, so this one takes forever, unless someone stops it.
        try await Task.sleep(for: .milliseconds(100))
        browser.write(to: folder.appending(path: "Stuck.csv")) { DispatchSemaphore(value: 0).wait() }
        quit()
        var isStuck: Bool { browser.filesInProgress.last?.name == "Stuck.csv" }
        try await Self.wait("the panel") { isStuck }
        try await Task.sleep(for: .seconds(1))
        let maps = NSApp.windows.filter(\.isVisible).compactMap { Monkey.view(TreemapNSView.self, in: $0.contentView) }
        guard let map = maps.first, let window = map.window else { throw Failure("There’s no map.") }
        // “Stop” is somewhere at the bottom of the map, on the right of its middle.
        for height in stride(from: 30.0, through: 60, by: 10) {
            for distance in stride(from: 0.0, through: 200, by: 10) where isStuck {
                let point = CGPoint(x: map.bounds.midX + distance, y: map.bounds.maxY - height)
                Self.click(map.convert(point, to: nil), in: window)
                try await Task.sleep(for: .milliseconds(30))
            }
        }
        try await Self.wait("the file to stop", for: .seconds(5)) { !isStuck }
        print("  stop a file while the app wants to quit: right")
    }
}
#endif
