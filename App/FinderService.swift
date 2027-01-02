import AppKit

/// Takes what comes from other apps: folders and saved scans that someone drops on the app's icon or opens in Finder, and
/// folders that they want to scan from Finder's menu. Each of them gets a window of its own.
@MainActor
final class FinderService: NSObject, NSApplicationDelegate {
    /// What still needs a window.
    private static var waiting: [URL] = []
    /// Goes on with the next one. Nil if there's nothing left to do.
    private static var nextStep: Task<Void, Never>?
    /// How many times in a row SwiftUI has come up with a window that isn't free.
    private static var wrongWindows = 0

    func applicationWillFinishLaunching(_ notification: Notification) {
        // If several things are opened at once, SwiftUI only passes on the first one. Should it do all of this in another
        // way one day, it has to do it alone.
        guard NSApp.delegate?.responds(to: #selector(NSApplicationDelegate.application(_:open:))) == true else { return }
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(openPlaces), forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenDocuments))
    }

    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.servicesProvider = self }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Only the system says why the app should quit.
        let (event, key) = (NSAppleEventManager.shared().currentAppleEvent, AEKeyword(kAEQuitReason))
        let reason = event?.attributeDescriptor(forKeyword: key) ?? event?.paramDescriptor(forKeyword: key)
        print("  asked to quit, reason: \(reason?.description ?? "none"), event: \(event?.description ?? "none")")
        return Quitting.shared.ask(isForSystem: reason != nil)
    }

    @objc private func openPlaces(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let list = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return }
        let items = list.numberOfItems == 0 ? [list] : (1...list.numberOfItems).compactMap(list.atIndex)
        let places = items.compactMap { $0.coerce(toDescriptorType: DescType(typeFileURL))?.fileURLValue }
        Self.open(Array(places.prefix(1)))
        Self.openWindows(for: Array(places.dropFirst()))
    }

    /// Called by macOS. The name has to match `NSMessage` in Info.plist.
    @objc func scanFolder(
        _ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        guard let folders = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !folders.isEmpty else { return }
        // From here on, it's the same as dropping them on the app's icon.
        NSWorkspace.shared.open(
            folders, withApplicationAt: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Opens each of some folders and saved scans in a window that's still free, or in a new one.
    static func openWindows(for places: [URL]) {
        guard places.count > 10 else { return open(places) }
        // Nobody wants that by accident. In a task, the question would hold up all others until someone has answered it.
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                let question = NSAlert()
                question.messageText = "Do you want to open \(places.count.formatted()) more windows?"
                question.informativeText = "Each folder gets a window of its own."
                question.addButton(withTitle: "Open")
                question.addButton(withTitle: "Cancel")
                if question.runModal() == .alertFirstButtonReturn { open(places) }
            }
        }
    }

    private static func open(_ places: [URL]) {
        waiting += places
        if nextStep == nil { findWindow() }
    }

    /// Lets SwiftUI find a window for the next place. It can only do that for one at a time. If it got another one while
    /// it's still making a window, that window would get both, and only show the last one.
    private static func findWindow() {
        nextStep = nil
        guard !waiting.isEmpty else { return }
        let place = waiting.removeFirst()
        // If it has no window by then, the others shouldn't have to wait any longer.
        findNextWindow(after: .seconds(10))
        NSApp.delegate?.application?(NSApp, open: [place])
    }

    private static func findNextWindow(after time: Duration) {
        nextStep?.cancel()
        nextStep = Task {
            try? await Task.sleep(for: time)
            if !Task.isCancelled { findWindow() }
        }
    }

    /// Opens a place in the window that SwiftUI has found for it.
    static func open(_ place: URL, in browser: Browser) {
        // It can be one that has just got something else. Then the place has to wait for another one.
        let isRight = browser.isFree || wrongWindows == 100
        wrongWindows = isRight ? 0 : wrongWindows + 1
        if isRight { browser.open(anyOf: [place]) } else { waiting.insert(place, at: 0) }
        // By then, SwiftUI knows that this window isn't free any more.
        findNextWindow(after: .milliseconds(50))
    }
}
