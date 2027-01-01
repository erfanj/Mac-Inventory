import AppKit

/// Takes what comes from other apps: folders and saved scans that someone drops on the app's icon or opens in Finder, and
/// folders that they want to scan from Finder's menu. Each of them gets a window of its own.
@MainActor
final class FinderService: NSObject, NSApplicationDelegate {
    /// What still needs a window. SwiftUI is looking for one for the first of them.
    private static var waiting: [URL] = []
    /// Ends that, so that the next one gets its turn.
    private static var search: Task<Void, Never>?
    /// How many times SwiftUI has come up with a window that isn't free.
    private static var wrongWindows = 0

    func applicationWillFinishLaunching(_ notification: Notification) {
        // If several things are opened at once, SwiftUI only passes on the first one. Should it do all of this in another way
        // one day, it has to do it alone.
        guard NSApp.delegate?.responds(to: #selector(NSApplicationDelegate.application(_:open:))) == true else { return }
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(openPlaces), forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenDocuments))
    }

    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.servicesProvider = self }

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
        if search == nil { findWindow() }
    }

    /// Lets SwiftUI find a window for the first place. It can only do that for one at a time. If it got the next one while
    /// it's still making a window, that window would get both, and only show the last one.
    private static func findWindow() {
        search = nil
        guard let place = waiting.first else { return }
        search = Task {
            // If there's no window by then, there won't be one.
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            waiting.removeFirst()
            findWindow()
        }
        NSApp.delegate?.application?(NSApp, open: [place])
    }

    /// Opens a place in the window that SwiftUI has found for it.
    static func open(_ place: URL, in browser: Browser) {
        search?.cancel()
        // It can be one that has just got something else. A moment later, SwiftUI knows that and finds another one.
        let isRight = browser.isFree || wrongWindows == 100
        wrongWindows = isRight ? 0 : wrongWindows + 1
        if isRight {
            waiting = Array(waiting.dropFirst())
            browser.open(anyOf: [place])
        } else if waiting.isEmpty {
            waiting = [place]
        }
        search = Task {
            try? await Task.sleep(for: .milliseconds(50))
            findWindow()
        }
    }
}
