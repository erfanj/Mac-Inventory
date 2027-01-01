import AppKit

/// Takes what comes from other apps: folders and saved scans that someone drops on the app's icon or opens in Finder, and
/// folders that they want to scan from Finder's menu. Each of them gets a window of its own.
@MainActor
final class FinderService: NSObject, NSApplicationDelegate {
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
        NSApp.delegate?.application?(NSApp, open: Array(places.prefix(1)))
        Self.openWindows(for: Array(places.dropFirst()))
    }

    /// Called by macOS. The name has to match `NSMessage` in Info.plist.
    @objc func scanFolder(
        _ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        Self.openWindows(for: pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? [])
    }

    /// Opens each of some folders and saved scans in a window of its own.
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

    /// The same as dropping one after the other on the app's icon. This way, each of them goes to a window that's still
    /// free, or gets a new one.
    private static func open(_ places: [URL]) {
        guard let first = places.first else { return }
        NSWorkspace.shared.open(
            [first], withApplicationAt: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration()
        ) { _, _ in
            Task { @MainActor in open(Array(places.dropFirst())) }
        }
    }
}
