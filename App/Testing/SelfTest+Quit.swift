#if DEBUG
import AppKit
import InventoryCore

/// Some people quit the app as soon as they've clicked on something.
extension SelfTest {
    /// Quits while the app is still writing files and moving others to the Trash. All of that has to happen first. If
    /// something goes wrong, people have to get to know about it.
    func testQuitting() async throws {
        func fail() {
            browser.write(to: folder.appending(path: "Failed.csv")) {
                Thread.sleep(forTimeInterval: 1)
                throw CocoaError(.fileWriteOutOfSpace)
            }
        }

        Watchdog.note("quit although something goes wrong")
        fail()
        quit()
        try await Self.wait("the problem") { browser.problem != nil }
        try await Task.sleep(for: .seconds(2))
        browser.problem = nil
        try await Task.sleep(for: .seconds(1))
        print("  quit although something goes wrong: right")

        Watchdog.note("close the window although something goes wrong")
        fail()
        try window.performClose(nil)
        try await Self.answer("OK")
        print("  close the window although something goes wrong: right")

        Watchdog.note("quit while there's a lot to do")
        try await quitInAHurry(with: try await Self.openNewWindow())
        try await Task.sleep(for: .seconds(60))
        throw Failure("The app doesn’t quit.")
    }

    /// In a task, nothing else could go on until the app has quit.
    private func quit() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }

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

        // A server doesn't answer, so this one takes forever. People have to be able to stop it, or they'd have to force the
        // app to quit.
        try await Task.sleep(for: .milliseconds(100))
        browser.write(to: folder.appending(path: "Stuck.csv")) { DispatchSemaphore(value: 0).wait() }
        quit()
        var isStuck: Bool { browser.filesInProgress.last?.name == "Stuck.csv" }
        try await Self.wait("the panel") { isStuck }
        try await Task.sleep(for: .seconds(1))
        for window in NSApp.windows {
            let map = Monkey.view(TreemapNSView.self, in: window.contentView)
            print("  \(type(of: window)) “\(window.title)” \(window.frame), visible: \(window.isVisible), main: \(window.canBecomeMain), map: \(map?.frame.debugDescription ?? "none")")
        }
        let end = ContinuousClock.now + .seconds(10)
        while Monkey.view(TreemapNSView.self, in: try window.contentView) == nil, ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(100))
        }
        print("  waited \(ContinuousClock.now - end + .seconds(10)) for the map")
        let window = try window
        print("picture \(window.windowNumber) waiting")
        fflush(stdout)
        try await Task.sleep(for: .seconds(2))
        guard let map = Monkey.view(TreemapNSView.self, in: window.contentView) else { throw Failure("There’s no map.") }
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
