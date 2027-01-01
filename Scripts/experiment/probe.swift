// Temporary: finds out how SwiftUI passes on several folders that are opened at once.
import AppKit
import SwiftUI

func log(_ text: String) {
    let file = UnsafePointer(strdup("\(Bundle.main.bundlePath).log")!)
    let line = text + "\n"
    let stream = fopen(file, "a")!
    fputs(line, stream)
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

    #if METHOD
    func application(_ application: NSApplication, open urls: [URL]) {
        log("delegate's method: \(urls.map(\.lastPathComponent))")
        if urls.count > 1 { for url in urls { NSApp.delegate?.application?(NSApp, open: [url]) } }
    }
    #endif

    #if EVENT
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(open(_:reply:)), forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenDocuments))
    }

    @objc func open(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let list = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return }
        let items = list.numberOfItems == 0 ? [list] : (1...list.numberOfItems).compactMap { list.atIndex($0) }
        let urls = items.compactMap(\.fileURLValue)
        log("event: \(urls.map(\.lastPathComponent))")
        for url in urls { NSApp.delegate?.application?(NSApp, open: [url]) }
    }
    #endif
}

struct ProbeWindow: View {
    @State private var url: URL?

    var body: some View {
        Text(url?.lastPathComponent ?? "nothing")
            .frame(width: 300, height: 200)
            .navigationTitle(url?.lastPathComponent ?? "free")
            .onOpenURL { new in
                log("onOpenURL: \(new.lastPathComponent), in a window with \(url?.lastPathComponent ?? "nothing")")
                #if LATER
                Task { url = new }
                #else
                url = new
                #endif
            }
            .handlesExternalEvents(preferring: url == nil ? ["*"] : [], allowing: url == nil ? ["*"] : [])
    }
}

@main struct Probe: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    var body: some Scene { WindowGroup { ProbeWindow() } }
}
