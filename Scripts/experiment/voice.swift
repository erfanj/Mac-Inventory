// Temporary. Prints what an app tells VoiceOver. Usage: voice <bundle identifier>
import AppKit
import ApplicationServices

setbuf(stdout, nil)
func note(_ text: String) { print(String(format: "%.1f", Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)), text) }
note("trusted: \(AXIsProcessTrusted())")
var app: NSRunningApplication?
for _ in 0..<600 where app == nil {
    app = NSRunningApplication.runningApplications(withBundleIdentifier: CommandLine.arguments[1]).first
    RunLoop.current.run(until: .now + 0.1)
}
guard let app else { note("no app"); exit(1) }
var observer: AXObserver?
let result = AXObserverCreateWithInfoCallback(app.processIdentifier, { _, element, notification, info, _ in
    var role: CFTypeRef?
    AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
    let text = (info as NSDictionary)["AXAnnouncementKey"] ?? ""
    note("\(notification) \(role as? String ?? "") \(text)")
}, &observer)
guard let observer else { note("no observer: \(result.rawValue)"); exit(1) }
let element = AXUIElementCreateApplication(app.processIdentifier)
for name in ["AXAnnouncementRequested", "AXLayoutChanged", "AXFocusedUIElementChanged", "AXSelectedChildrenChanged"] {
    note("\(name): \(AXObserverAddNotification(observer, element, name as CFString, nil).rawValue)")
}
CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
RunLoop.main.run(until: .now + 120)
