// Temporary: finds out how SwiftUI passes on several folders that are opened at once.
import AppKit
import SwiftUI

func log(_ text: String) {
    let file = UnsafePointer(strdup("\(Bundle.main.bundlePath).log")!)
    let stream = fopen(file, "a")!
    fputs(text + "\n", stream)
    fclose(stream)
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        log("launched, the delegate is \(type(of: NSApp.delegate!))")
        for second in [6.0, 14.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + second) {
                log("windows after \(Int(second)) s: \(NSApp.windows.filter(\.isVisible).map(\.title).sorted())")
            }
        }
    }

    /// The same as dropping it on the app's icon.
    static func sendAgain(_ urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                do {
                    _ = try await NSWorkspace.shared.open(
                        [url], withApplicationAt: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
                    log("sent \(url.lastPathComponent) again")
                } catch { log("couldn't send \(url.lastPathComponent) again: \(error)") }
            }
        }
    }

    #if METHOD
    func application(_ application: NSApplication, open urls: [URL]) {
        log("delegate's method: \(urls.map(\.lastPathComponent))")
        if urls.count > 1 { Self.sendAgain(urls) }
    }
    #endif

    #if EVENT || RESEND
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(open(_:reply:)), forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenDocuments))
    }

    @objc func open(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let list = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return log("nothing in the event") }
        let items = list.numberOfItems == 0 ? [list] : (1...list.numberOfItems).compactMap { list.atIndex($0) }
        let urls = items.compactMap { $0.coerce(toDescriptorType: DescType(typeFileURL))?.fileURLValue }
        log("event: \(urls.map(\.lastPathComponent)), the delegate takes it: \(NSApp.delegate?.responds(to: #selector(NSApplicationDelegate.application(_:open:))) ?? false)")
        #if EVENT
        for url in urls { NSApp.delegate?.application?(NSApp, open: [url]) }
        #else
        NSApp.delegate?.application?(NSApp, open: Array(urls.prefix(1)))
        Self.sendAgain(Array(urls.dropFirst()))
        #endif
    }
    #endif
}

struct ProbeWindow: View {
    @State private var url: URL?
    @State private var isTaken = false

    var body: some View {
        Text(url?.lastPathComponent ?? "nothing")
            .frame(width: 300, height: 200)
            .navigationTitle(url?.lastPathComponent ?? "free")
            .onOpenURL { new in
                log("onOpenURL: \(new.lastPathComponent), in a window with \(url?.lastPathComponent ?? "nothing")")
                isTaken = true
                Task {
                    try? await Task.sleep(for: .milliseconds(300))  // The app asks the disk first.
                    url = new
                }
            }
            .handlesExternalEvents(preferring: isTaken ? [] : ["*"], allowing: isTaken ? [] : ["*"])
    }
}

@main struct Probe: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    var body: some Scene { WindowGroup { ProbeWindow() } }
}
