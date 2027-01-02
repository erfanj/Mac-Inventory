#if DEBUG
import AppKit
import InventoryCore

/// Temporary. Who keeps the files that were in a window after it was closed?
extension SelfTest {
    func testClosing() async throws {
        let place = URL(filePath: "/Users/Shared/Mac Inventory Demo", directoryHint: .isDirectory)
        let results = URL(filePath: Self.value(of: "--output") ?? "").deletingLastPathComponent()
        let ways: [(name: String, act: @MainActor (NSWindow) async throws -> Void)] = [
            ("nothing", { _ in }),
            ("layout", { window in
                window.contentView?.needsLayout = true
                window.contentView?.layoutSubtreeIfNeeded()
            }),
            ("display", { window in
                window.contentView?.needsDisplay = true
                window.displayIfNeeded()
            }),
            ("an event", { _ in Self.postEvent() }),
            ("leave and come back", { _ in
                NSApp.hide(nil)
                try await Self.wait("the app to go away") { !NSApp.isActive }
                try await Task.sleep(for: .seconds(1))
                try await Self.comeBack()
            }),
            ("another view", { $0.contentView = NSView() }),
        ]
        for (number, way) in ways.enumerated() {
            let browser = number == 0 ? self.browser : try await Self.openNewWindow()
            browser.open(place)
            try await Self.wait("the scan") { browser.canSave && !browser.isScanning }
            try await Self.wait("the numbers") { browser.legend != nil && !browser.largestFiles.isEmpty }
            browser.select(browser.tree?.children(of: .root).first)
            try await Task.sleep(for: .seconds(2))
            func find() throws -> (window: () -> NSWindow?, map: () -> TreemapNSView?, files: () -> AnyObject?) {
                let window = try window
                let map = Monkey.view(TreemapNSView.self, in: window.contentView)
                guard let tree = browser.tree else { throw Failure("There’s nothing.") }
                // The array's elements are in an object.
                let files = unsafeBitCast(tree.nodes, to: AnyObject.self)
                return ({ [weak window] in window }, { [weak map] in map }, { [weak files] in files })
            }
            let (closed, map, files) = try find()
            func describe(_ situation: String) {
                print("  \(way.name), \(situation): window \(closed() != nil), map \(map() != nil), files \(files() != nil)")
            }
            describe("before closing")
            closed()?.performClose(nil)
            try await Self.wait("the window to close") { closed()?.isVisible != true }
            try await Task.sleep(for: .seconds(2))
            describe("closed")
            if let window = closed() { try await way.act(window) }
            try await Task.sleep(for: .seconds(1))
            describe("afterwards")
            if number == 0, let object = files() {
                let address = "\(Unmanaged.passUnretained(object).toOpaque())"
                let process = Process()
                process.executableURL = URL(filePath: "/usr/bin/sudo")
                process.arguments = ["-n", "/usr/bin/leaks", "--trace=\(address)", "\(getpid())"]
                let file = results.appending(path: "who keeps it.txt")
                try Data().write(to: file)
                process.standardOutput = try FileHandle(forWritingTo: file)
                process.standardError = process.standardOutput
                Watchdog.note("leaks")
                try process.run()
                try await Self.wait("leaks", for: .seconds(100)) { !process.isRunning }
            }
        }
    }
}
#endif
