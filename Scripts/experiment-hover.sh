#!/bin/bash
# Temporary: how long do explanations stay when the pointer has left?
# Usage: experiment-hover.sh <the app>|samples
set -u
app="$1"
results="$PWD/build/results"
mkdir -p "$results" build/Sample.app/Contents/MacOS

cat > build/sample.swift <<'S'
import SwiftUI

@MainActor @Observable
final class Model {
    var clicks: [String] = []
    var over: [String] = []
}

@main
struct Sample: App {
    @State private var model = Model()
    var body: some Scene {
        WindowGroup {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 30) {
                    control("plain").help("Explains plain")
                    Menu("Menu", systemImage: "line.3.horizontal.decrease.circle") { Button("Item") {} }
                        .menuStyle(.borderlessButton).labelStyle(.iconOnly).fixedSize()
                        .help("Explains menu").accessibilityIdentifier("menu")
                    control("overlay")
                        .overlay { Explanation(text: "Explains overlay", isPassive: true).accessibilityHidden(true) }
                        .accessibilityHint("Explains overlay")
                    control("background")
                        .background { Explanation(text: "Explains background", isPassive: false).accessibilityHidden(true) }
                        .accessibilityHint("Explains background")
                    control("hovered").modifier(Hovered(text: "Explains hovered"))
                    OldButton().fixedSize()
                    Spacer()
                }
                .padding(40)
                .frame(width: 250)
                VStack {
                    Color.blue.opacity(0.2)
                    Text("clicks \(model.clicks.joined(separator: " ")), over \(model.over.joined(separator: " "))")
                        .accessibilityIdentifier("state")
                }
            }
            .frame(width: 800, height: 500)
        }
    }

    private func control(_ name: String) -> some View {
        Button(name, systemImage: "star") { model.clicks.append(name) }
            .buttonStyle(.plain)
            .onHover { if $0 { model.over.append(name) } }
            .accessibilityIdentifier(name)
    }
}

/// An explanation that AppKit shows, not SwiftUI.
struct Explanation: NSViewRepresentable {
    let text: String
    let isPassive: Bool
    func makeNSView(context: Context) -> NSView { isPassive ? PassiveView() : NSView() }
    func updateNSView(_ view: NSView, context: Context) { view.toolTip = text }
    final class PassiveView: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
}

/// SwiftUI's own, but only while the pointer is there.
struct Hovered: ViewModifier {
    let text: String
    @State private var isOver = false
    func body(content: Content) -> some View {
        content.help(isOver ? text : "").onHover { isOver = $0 }.accessibilityHint(text)
    }
}

struct OldButton: NSViewRepresentable {
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "AppKit", target: nil, action: nil)
        button.toolTip = "Explains AppKit"
        button.setAccessibilityIdentifier("appkit")
        return button
    }
    func updateNSView(_ view: NSButton, context: Context) {}
}
S
cat > build/Sample.app/Contents/Info.plist <<'S'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Sample</string>
<key>CFBundleIdentifier</key><string>io.github.erfanj.HoverSample</string>
<key>CFBundleName</key><string>Hover Sample</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
S
cat > build/hover.swift <<'S'
import AppKit
import ApplicationServices

// hover <process> <folder for pictures> <from>><control>><to>[:fast][:photo] …, places as parts of the window's width and height, or "menu"
setvbuf(stdout, nil, _IOLBF, 0)
let process = Int32(CommandLine.arguments[1])!
let folder = CommandLine.arguments[2]
let app = AXUIElementCreateApplication(process)
func wait(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
func get(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func text(_ element: AXUIElement, _ name: String) -> String { get(element, name) as? String ?? "" }
func find(_ element: AXUIElement, where isWanted: (AXUIElement) -> Bool) -> [AXUIElement] {
    (isWanted(element) ? [element] : []) + (get(element, "AXChildren") as? [AXUIElement] ?? []).flatMap { find($0, where: isWanted) }
}
func frame(of element: AXUIElement) -> CGRect {
    var (point, size) = (CGPoint.zero, CGSize.zero)
    if let value = get(element, "AXPosition") { AXValueGetValue(value as! AXValue, .cgPoint, &point) }
    if let value = get(element, "AXSize") { AXValueGetValue(value as! AXValue, .cgSize, &size) }
    return CGRect(origin: point, size: size)
}
func explanation() -> String? {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let window = all.first {
        $0[kCGWindowOwnerPID as String] as? Int32 == process && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0
    }
    let bounds = window?[kCGWindowBounds as String] as? [String: Double]
    return bounds.map { "\(Int($0["Width"] ?? 0))x\(Int($0["Height"] ?? 0))" }
}
var pointer = CGPoint(x: 400, y: 14)
func send(_ point: CGPoint) {
    let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
    event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(point.x - pointer.x))
    event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(point.y - pointer.y))
    event?.post(tap: .cghidEventTap)
    pointer = point
}
/// slow: like a careful hand. flick: like a quick hand, a quarter of a second at 120 events per second. fast: fast right
/// from the start. jump: just one event. nudge: one small step, then a jump.
func glide(to point: CGPoint, how: String = "slow") {
    let start = pointer
    func go(_ part: Double) {
        send(CGPoint(x: (start.x + (point.x - start.x) * part).rounded(), y: (start.y + (point.y - start.y) * part).rounded()))
    }
    switch how {
    case "jump": go(1)
    case "nudge":
        send(CGPoint(x: start.x + 2, y: start.y))
        wait(0.016)
        go(1)
    case "flick":
        for step in 1...30 {
            let time = Double(step) / 30
            go(pow(time, 3) * (10 - 15 * time + 6 * time * time))
            wait(1 / 120)
        }
    default:
        for step in 1...50 {
            let time = Double(step) / 50
            go(how == "fast" ? 1 - pow(1 - time, 3) : time * time * (3 - 2 * time))
            wait(0.01)
        }
    }
}
func click(_ point: CGPoint) {
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        wait(0.05)
    }
}
func photo(_ name: String) {
    let camera = Process()
    camera.executableURL = URL(filePath: "/usr/sbin/screencapture")
    camera.arguments = ["-x", "\(folder)/\(name.replacingOccurrences(of: "/", with: "-")).png"]
    try? camera.run()
    camera.waitUntilExit()
}
func windows() -> [AXUIElement] { (get(app, "AXWindows") as? [AXUIElement] ?? []).filter { text($0, "AXRole") == "AXWindow" } }
for _ in 0..<50 where windows().isEmpty { wait(0.2) }
guard let window = windows().first else { print("no window"); exit(1) }
let room = frame(of: window)
func point(_ name: String) -> CGPoint {
    let numbers = name.split(separator: "x").compactMap { Double($0) }
    guard numbers.count == 2 else { return CGPoint(x: 400, y: 12) }
    return CGPoint(x: (room.minX + room.width * numbers[0]).rounded(), y: (room.minY + room.height * numbers[1]).rounded())
}
/// Finds a control by its name or identifier, by the beginning of its identifier ("collect-*"), or by that of its
/// explanation ("help=/Users").
func control(_ name: String) -> AXUIElement? {
    let found = find(window) { element in
        let names = [text(element, "AXTitle"), text(element, "AXDescription"), text(element, "AXIdentifier")]
        if name.hasPrefix("help=") { return text(element, "AXHelp").hasPrefix(name.dropFirst(5)) }
        if name.hasPrefix("text=") { return text(element, "AXValue") == name.dropFirst(5) }
        return name.hasSuffix("*") ? names[2].hasPrefix(name.dropLast()) : names.contains(name)
    }
    // The list on the left comes first. Of several rows, the last ones can be out of view.
    let isOneOfMany = name.hasPrefix("text=") || name.hasPrefix("help=") || name.hasSuffix("*")
    return isOneOfMany ? found.first { room.contains(frame(of: $0)) } : found.last
}
let quietPlace = CGPoint(x: room.midX, y: room.minY + 8)
for task in CommandLine.arguments.dropFirst(3) {
    let parts = task.split(separator: ":").map(String.init)
    if parts[0] == "click" {
        for name in parts.dropFirst() {
            guard let element = control(name) else { print("  \(name): not there"); continue }
            glide(to: CGPoint(x: frame(of: element).midX, y: frame(of: element).midY))
            click(pointer)
            wait(0.2)
            print("  \(name) explains itself to VoiceOver as “\(text(element, "AXHelp"))”")
        }
        let state = control("state").map { text($0, "AXValue") + text($0, "AXTitle") }
        print("  \(state ?? "no state")")
        continue
    }
    if parts[0] == "open" {
        // The folder in the list with this name.
        let rows = find(window) { text($0, "AXSubrole") == "AXOutlineRow" }
        for row in rows where !find(row, where: { text($0, "AXValue") == parts[1] }).isEmpty {
            print("  open \(parts[1]): \(AXUIElementSetAttributeValue(row, "AXDisclosing" as CFString, true as CFBoolean).rawValue)")
        }
        wait(0.5)
        continue
    }
    // control:where to:how:how often
    glide(to: quietPlace)
    wait(0.3)
    guard let element = control(parts[0]) else { print("  \(task): not there"); continue }
    var results: [String] = []
    for _ in 0..<(parts.count > 3 ? Int(parts[3])! : 1) {
        glide(to: CGPoint(x: frame(of: element).midX.rounded(), y: frame(of: element).midY.rounded()))
        var start = Date()
        while explanation() == nil, Date().timeIntervalSince(start) < 4 { wait(0.05) }
        guard let size = explanation() else {
            results.append("NO EXPLANATION at \(pointer) for \(text(element, "AXRole")) \(frame(of: element))")
            photo("nothing for \(parts.count > 4 ? parts[4] : parts[0].replacingOccurrences(of: "*", with: ""))")
            continue
        }
        if parts.count > 4 { photo("before \(parts[4])") }
        wait(0.4)
        glide(to: point(parts[1]), how: parts[2])
        start = Date()
        if parts.count > 4 { wait(0.5); photo("after \(parts[4])") }
        while explanation() == size, Date().timeIntervalSince(start) < 3 { wait(0.05) }
        let gone = Date().timeIntervalSince(start)
        results.append(gone < 1.5 ? "right" : gone < 3 ? "LATE" : "STAYED")
        // A click makes all explanations go away.
        glide(to: quietPlace)
        if explanation() != nil { click(quietPlace); wait(0.5) }
        wait(0.3)
    }
    print("  \(task): \(results.joined(separator: ", "))")
}
S
swiftc -parse-as-library -target arm64-apple-macos15.0 build/sample.swift -o build/Sample.app/Contents/MacOS/Sample &
swiftc -target arm64-apple-macos15.0 build/hover.swift -o build/hover &
wait
for client in "$PWD/build/hover" /bin/bash; do
    sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags) VALUES ('kTCCServiceAccessibility', '$client', 1, 2, 3, 1, 0, 'UNUSED', 0);" || true
done

try() { # <name of the executable> <folder> <tasks>
    mkdir -p "$results/$2"
    perl -e 'alarm shift; exec @ARGV' 280 build/hover "$(pgrep -x "$1" | head -1)" "$results/$2" "${@:3}"
}
if [ "$app" = samples ]; then
    echo "######## sample"
    open -n build/Sample.app --args -ApplePersistenceIgnoreState YES
    sleep 3
    to=0.7x0.5
    try Sample sample click:plain:overlay:background:hovered plain:$to:slow plain:$to:flick:2 plain:$to:fast plain:$to:jump plain:$to:nudge \
        menu:$to:flick menu:$to:fast overlay:$to:flick overlay:$to:fast:2 overlay:$to:jump background:$to:fast background:$to:jump \
        hovered:$to:flick hovered:$to:fast:2 hovered:$to:jump appkit:$to:fast appkit:$to:jump
    pkill -x Sample
else
    home="/Users/Shared/Mac Inventory Demo Home"
    demo="/Users/Shared/Mac Inventory Demo"
    map=0.5x0.6
    name="text=Photos Library.photoslibrary"
    echo "######## the app, lists"
    open -n -a "$app" --args --scan "$home" -homeFolder "$home" -viewOptions standard -ApplePersistenceIgnoreState YES
    sleep 5
    try "Mac Inventory" app click:Largest "help=/Users:$map:jump:1:row" "help=/Users:$map:slow" \
        "click:Clean Up" "suggestion-*:$map:jump:1:suggestion" "collect-*:$map:jump:1:collect"
    pkill -x "Mac Inventory"
    sleep 2
    for look in Light Dark; do
        echo "######## the app, $look"
        open -n -a "$app" --args --scan "$demo" -viewOptions standard -ApplePersistenceIgnoreState YES -AppleInterfaceStyle $look
        sleep 5
        try "Mac Inventory" app open:Pictures "$name:$map:jump:1:name $look" "click:$name" "$name:$map:slow:1:selected $look" \
            "text=Movies:$map:jump"
        pkill -x "Mac Inventory"
        sleep 2
    done
fi
ls ~/Library/Logs/DiagnosticReports | grep -i "inventory\|sample" && echo "It crashed."
exit 0
