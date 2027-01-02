#if DEBUG
import AppKit
import InventoryCore

/// Some people quit the app as soon as they've clicked on something.
extension SelfTest {
    /// Quits while the app is still writing files and moving others to the Trash. All of that has to happen first. If
    /// something goes wrong, people have to get to know about it.
    func testQuitting() async throws {
        let place = folder.appending(path: "Things", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for number in 1...300 { try Data(repeating: 1, count: 5000).write(to: place.appending(path: "\(number)")) }
        let failed = folder.appending(path: "Failed.csv")
        /// In a task, nothing else could go on until the app has quit.
        func quit() { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
        func fail() {
            browser.write(to: failed) {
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
        Self.openNewWindow()
        try await Self.wait("a new window") { (try? window) != nil }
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
        quit()
        try await Task.sleep(for: .seconds(60))
        throw Failure("The app doesn’t quit.")
    }
}
#endif
