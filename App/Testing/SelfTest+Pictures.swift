#if DEBUG
import AppKit
import InventoryCore

extension SelfTest {
    /// Takes pictures of what people see, because that's different on each version of macOS. Needs the folders from
    /// `Scripts/make-demo-folder.swift`:
    ///
    ///     --self-test pictures --demo "/Users/Shared/Mac Inventory Demo" --pictures ~/Desktop
    func takePictures() async throws {
        guard let demo = Self.value(of: "--demo"), let place = Self.value(of: "--pictures") else {
            throw Failure("Where are the files, and where should the pictures go?")
        }
        let pictures = URL(filePath: place, directoryHint: .isDirectory)
        let window = try window
        browser.options = ViewOptions()
        window.setContentSize(NSSize(width: 1100, height: 720))
        window.center()
        func take(_ name: String, of window: NSWindow) async throws {
            try await Task.sleep(for: .milliseconds(900))
            let camera = Process()
            camera.executableURL = URL(filePath: "/usr/sbin/screencapture")
            camera.arguments = ["-x", "-o", "-l\(window.windowNumber)", pictures.appending(path: "\(name).png").filePath]
            try camera.run()
            try await Self.wait("a picture") { !camera.isRunning }
        }

        try await take("start", of: window)
        Inspector.show(.legend)
        browser.open(URL(filePath: demo))
        try await Self.wait("the scan") { browser.canSave && !browser.isScanning && browser.legend != nil }
        try await take("kinds", of: window)
        browser.options.coloring = .modified
        try await take("ages", of: window)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await take("ages dark", of: window)
        browser.options.coloring = .kind
        try await take("kinds dark", of: window)
        NSApp.appearance = nil
        Inspector.show(.largest)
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
            try await Task.sleep(for: .milliseconds(500))
            if let settings = NSApp.windows.first(where: { $0.isVisible && $0 != window && $0.canBecomeKey }) {
                try await take("settings", of: settings)
            }
        }
    }
}
#endif
