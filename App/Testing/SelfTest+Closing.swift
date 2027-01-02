#if DEBUG
import AppKit
import InventoryCore

/// Temporary. What does macOS do when someone wants to quit while the app is waiting already?
extension SelfTest {
    func testAsking() async throws {
        let way = Self.value(of: "--way") ?? ""
        let start = ContinuousClock.now
        func say(_ text: String) {
            let time = (ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds], width: .narrow))
            print("  \(time) in \(RunLoop.main.currentMode?.rawValue ?? "no mode"): \(text)")
        }
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            say("event “\(event.charactersIgnoringModifiers ?? "")”")
            return event
        }
        for name in [
            NSMenu.willSendActionNotification, NSMenu.didSendActionNotification, NSApplication.willTerminateNotification,
        ] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
                nonisolated(unsafe) let item = note.userInfo?["MenuItem"] as? NSMenuItem
                MainActor.assumeIsolated { say("\(name.rawValue) \(item?.title ?? "")") }
            }
        }
        var quitItem: NSMenuItem? {
            NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.keyEquivalent == "q" }
        }
        func describe(_ situation: String) {
            quitItem?.menu?.update()
            let action = quitItem?.action.map(NSStringFromSelector) ?? "none"
            say(
                "\(situation): item “\(quitItem?.title ?? "none")”, enabled: \(quitItem?.isEnabled ?? false), action: \(action), "
                    + "target: \(quitItem?.target.map { String(describing: type(of: $0)) } ?? "none"), "
                    + "modal window: \(NSApp.modalWindow != nil), shutting down: \(Errand.isWaiting)")
        }
        func pressKeys() {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: NSApp.keyWindow?.windowNumber ?? 0, context: nil, characters: "q",
                charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12)
            if let event { NSApp.postEvent(event, atStart: false) }
        }

        describe("before")
        browser.write(to: folder.appending(path: "Stuck.csv")) { DispatchSemaphore(value: 0).wait() }
        pressKeys()
        try await Task.sleep(for: .seconds(4))
        describe("while it waits")
        switch way {
        case "keys": pressKeys()
        case "item":
            if let menu = quitItem?.menu, let item = quitItem { menu.performActionForItem(at: menu.index(of: item)) }
        case "terminate": DispatchQueue.main.async { NSApp.terminate(nil) }
        case "running": say("\(NSRunningApplication.current.terminate())")
        case "script":
            let command = Process()
            command.executableURL = URL(filePath: "/usr/bin/osascript")
            command.arguments = ["-e", "ignoring application responses", "-e",
                "tell application id \"\(Bundle.main.bundleIdentifier ?? "")\" to quit", "-e", "end ignoring"]
            try command.run()
        case "reply": NSApp.reply(toApplicationShouldTerminate: true)
        default: break
        }
        try await Task.sleep(for: .seconds(4))
        describe("afterwards")
        NSApp.reply(toApplicationShouldTerminate: false)
        try await Task.sleep(for: .seconds(1))
        describe("after the answer no")
        pressKeys()
        try await Task.sleep(for: .seconds(1))
        describe("after another ⌘Q")
    }
}
#endif
