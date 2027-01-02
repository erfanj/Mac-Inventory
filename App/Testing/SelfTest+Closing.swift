#if DEBUG
import AppKit
import InventoryCore

/// Temporary. What does macOS 26 do with a window that was closed, once a message is gone?
extension SelfTest {
    func testClosing() async throws {
        func describe(_ moment: String) {
            print("  \(moment): key \(NSApp.keyWindow?.windowNumber ?? 0), main \(NSApp.mainWindow?.windowNumber ?? 0), hasWindow \(browser.hasWindow)")
            for window in NSApp.windows {
                print("    \(window.windowNumber) \(type(of: window)) “\(window.title)”, visible: \(window.isVisible), main: \(window.canBecomeMain)")
            }
        }
        let place = folder.appending(path: "Things", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for number in 1...20 { try Data(repeating: 1, count: 5000).write(to: place.appending(path: "\(number)")) }

        try await Task.sleep(for: .seconds(3))
        let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        try await Task.sleep(for: .seconds(5))
        print("  start screen: \(Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 50_000_000) %")
        browser.open(place)
        try await Self.wait("the scan") { browser.canSave && !browser.isScanning }
        do { try await rest() } catch { print("  \(error)") }
        for (name, way) in [("performClose", 0), ("close", 1), ("performClose with an event", 2)] {
            print("  == \(name)")
            let browser = way == 0 ? browser : try await Self.openNewWindow()
            try await Task.sleep(for: .seconds(1))
            browser.write(to: folder.appending(path: "Failed.csv")) {
                Thread.sleep(forTimeInterval: 2)
                throw CocoaError(.fileWriteOutOfSpace)
            }
            describe("before")
            let window = try window
            if way == 1 { window.close() } else { window.performClose(nil) }
            try await Task.sleep(for: .milliseconds(200))
            describe("closed")
            try await Task.sleep(for: .milliseconds(800))
            if way == 2 { Self.postEvent() }
            describe("closed for a while")
            try await Self.wait("the message") { NSApp.modalWindow != nil }
            try await Task.sleep(for: .milliseconds(300))
            describe("with the message")
            try await Self.answer("OK")
            describe("right after the message")
            try await Task.sleep(for: .seconds(1))
            describe("a second later, hasWindow \(browser.hasWindow)")
            if let back = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
                print("  It’s the same window: \(back === window)")
                browser.open(place)
                try await Task.sleep(for: .seconds(2))
                print("  Scan: \(browser.tree?.nodes.count ?? 0) items, title “\(back.title)”, map \(Monkey.view(TreemapNSView.self, in: back.contentView) != nil)")
                print("picture \(back.windowNumber) back \(way)")
                try await Task.sleep(for: .seconds(2))
                back.performClose(nil)
                try await Task.sleep(for: .seconds(1))
                describe("closed again")
            }
        }
    }

    /// What does VoiceOver get to hear?
    func testVoice() async throws {
        let place = folder.appending(path: "Things", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place.appending(path: "Movies"), withIntermediateDirectories: true)
        for (name, size) in [("Movies/Film.mov", 6), ("Movies/Clip.mov", 4), ("Notes.txt", 5), ("Song.mp3", 3)] {
            try Data(repeating: 1, count: size * 1_000_000).write(to: place.appending(path: name))
        }
        func note(_ text: String) {
            print(String(format: "%.1f", Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)), text)
        }
        func describeTiles() throws {
            let map = Monkey.view(TreemapNSView.self, in: try window.contentView)
            for case let tile as NSAccessibilityElement in map?.accessibilityChildren() ?? [] {
                note("  \(tile.accessibilityLabel() ?? "") \(tile.accessibilityValue() ?? "") \(tile.isAccessibilitySelected())")
            }
        }
        func press(_ character: String, _ code: UInt16, _ name: String) async throws {
            note(name)
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: try window.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)
            if let event { try window.sendEvent(event) }
            try await Task.sleep(for: .seconds(3))
            try describeTiles()
        }
        note("voice over: \(NSWorkspace.shared.isVoiceOverEnabled)")
        try await Task.sleep(for: .seconds(3))
        note("scan")
        browser.open(place)
        try await Self.wait("the scan") { browser.canSave && !browser.isScanning }
        try await Task.sleep(for: .seconds(4))
        try describeTiles()
        for (character, code, name) in [
            ("\u{F703}", 124, "right"), ("\u{F703}", 124, "right"), ("\u{F701}", 125, "down"), ("\u{F702}", 123, "left"),
            ("\r", 36, "return"), ("\u{1B}", 53, "escape"), ("\u{1B}", 53, "escape"),
        ] as [(String, UInt16, String)] { try await press(character, code, name) }
    }
}
#endif
