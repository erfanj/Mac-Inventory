#if DEBUG
import AppKit
import InventoryCore

/// Temporary. What does macOS send when someone really logs out, and what happens if an app says no?
extension SelfTest {
    func testLogout() async throws {
        let start = ContinuousClock.now
        func say(_ text: String) {
            let time = (ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds], width: .narrow))
            print("  \(time) in \(RunLoop.main.currentMode?.rawValue ?? "no mode"): \(text)")
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: nil
        ) { _ in MainActor.assumeIsolated { say("willPowerOffNotification") } }
        // Because of this, the app says no after a while. Otherwise, the test would end together with the person's session.
        browser.write(to: folder.appending(path: "Stuck.csv")) { DispatchSemaphore(value: 0).wait() }
        Quitting.shared.patience = .seconds(8)
        say("ready")
        try await Self.wait("someone to log out", for: .seconds(150)) { Quitting.shared.isWanted }
        say("it waits")
        try await Task.sleep(for: .seconds(3))
        say("current event: \(NSAppleEventManager.shared().currentAppleEvent?.description ?? "none")")
        try await Self.wait("the app to say no", for: .seconds(20)) { RunLoop.main.currentMode != .modalPanel }
        say("it has said no")
        try await Task.sleep(for: .seconds(15))
        say("the person is still there")
    }
}
#endif
