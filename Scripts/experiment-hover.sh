#!/bin/bash
# Temporary: how long do explanations stay when the pointer has left?
# Usage: experiment-hover.sh <the app>|samples
set -u
app="$1"
results="$PWD/build/results"
mkdir -p "$results" build/Sample.app/Contents/MacOS

cat > build/sample.swift <<'S'
import SwiftUI

/// What the area on the right does when the pointer moves over it.
let area = UserDefaults.standard.string(forKey: "area") ?? "color"

@MainActor @Observable
final class Model {
    var place = ""
    var count = 0
}

@main
struct Sample: App {
    @State private var model = Model()
    var body: some Scene {
        WindowGroup {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 30) {
                    Button("Plain button", systemImage: "star") {}.buttonStyle(.plain).help("A plain button").accessibilityIdentifier("plain")
                    Menu("Menu", systemImage: "line.3.horizontal.decrease.circle") { Button("Item") {} }
                        .menuStyle(.borderlessButton).labelStyle(.iconOnly).fixedSize()
                        .help("A menu with something").accessibilityIdentifier("menu")
                    Spacer()
                }
                .padding(40)
                .frame(width: 250)
                VStack(spacing: 0) {
                    if area == "color" { Color.blue.opacity(0.2) } else { Area(model: model) }
                    if area != "quiet" { PlaceText(model: model) }
                }
            }
            .frame(width: 800, height: 500)
        }
    }
}

struct PlaceText: View {
    let model: Model
    var body: some View {
        Text(model.place.isEmpty ? "Nowhere" : model.place).frame(maxWidth: .infinity, alignment: .leading).padding(8)
    }
}

struct Area: NSViewRepresentable {
    let model: Model
    func makeNSView(context: Context) -> AreaView { AreaView(model: model) }
    func updateNSView(_ view: AreaView, context: Context) {}
}

final class AreaView: NSView {
    let model: Model
    init(model: Model) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .init(red: 0, green: 0.5, blue: 0, alpha: 0.2)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseMoved(with event: NSEvent) { show("\(Int(event.locationInWindow.x / 20))") }
    override func mouseExited(with event: NSEvent) { show("") }
    private func show(_ place: String) {
        guard area != "quiet", place != model.place else { return }
        if area == "later" {
            Task { try? await Task.sleep(for: .milliseconds(60)); model.place = place }
        } else {
            model.place = place
        }
    }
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
/// Slowly at first, then fast, then slower and slower. Or fast right from the start.
func glide(to point: CGPoint, isFast: Bool = false) {
    let start = pointer
    for step in 1...50 {
        let time = Double(step) / 50
        let part = isFast ? 1 - pow(1 - time, 3) : time * time * (3 - 2 * time)
        send(CGPoint(x: (start.x + (point.x - start.x) * part).rounded(), y: (start.y + (point.y - start.y) * part).rounded()))
        wait(0.01)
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
for task in CommandLine.arguments.dropFirst(3) {
    let options = task.split(separator: ":").map(String.init)
    let parts = options[0].split(separator: ">").map(String.init)
    let isFast = options.contains("fast")
    glide(to: CGPoint(x: 400, y: 12))
    for _ in 0..<120 where explanation() != nil { wait(0.1) }
    wait(0.3)
    if parts[0] != "menu" { glide(to: point(parts[0])); wait(0.5) }
    let found = find(window) { [text($0, "AXTitle"), text($0, "AXDescription"), text($0, "AXIdentifier")].contains(parts[1]) }
    guard let element = found.last else { print("  \(task): not there"); continue }
    let place = frame(of: element)
    glide(to: CGPoint(x: place.midX.rounded(), y: place.midY.rounded()), isFast: isFast)
    var start = Date()
    while explanation() == nil, Date().timeIntervalSince(start) < 4 { wait(0.05) }
    guard let size = explanation() else { print("  \(task): NO EXPLANATION"); continue }
    let appeared = String(format: "%.1f", Date().timeIntervalSince(start))
    if options.contains("photo") { photo("\(task)") } else { wait(0.4) }
    glide(to: point(parts[2]), isFast: isFast)
    start = Date()
    while explanation() == size, Date().timeIntervalSince(start) < 13 { wait(0.05) }
    let gone = Date().timeIntervalSince(start)
    print("  \(task): appeared after \(appeared) s, " + (gone < 1.5 ? "right" : "STAYED FOR \(String(format: "%.1f", gone)) s"))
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
    perl -e 'alarm shift; exec @ARGV' 200 build/hover "$(pgrep -x "$1" | head -1)" "$results/$2" "${@:3}"
}
if [ "$app" = samples ]; then
    for area in color updates; do
        echo "######## sample, area: $area"
        open -n build/Sample.app --args -area $area -ApplePersistenceIgnoreState YES
        sleep 3
        try Sample "sample $area" "menu>menu>0.7x0.5" "menu>menu>0.7x0.5:fast" "0.7x0.5>menu>0.7x0.5" "0.7x0.5>menu>0.7x0.5:fast" \
            "menu>menu>0.7x0.5:photo" "0.7x0.5>menu>0.7x0.5:fast:photo" "0.1x0.9>menu>0.1x0.9:fast:photo" "0.7x0.5>plain>0.7x0.5:fast"
        pkill -x Sample
        sleep 1
    done
else
    echo "######## the app"
    home="/Users/Shared/Mac Inventory Demo Home"
    open -a "$app" --args --scan "$home" -homeFolder "$home" -viewOptions standard -ApplePersistenceIgnoreState YES
    sleep 6
    map=0.5x0.6
    try "Mac Inventory" app "menu>filter>$map" "menu>filter>$map:fast" "$map>filter>$map" "$map>filter>$map:fast" \
        "menu>filter>$map:photo" "$map>filter>$map:fast:photo" "0.1x0.8>filter>0.1x0.8:fast" "0.85x0.95>filter>0.85x0.95:fast" \
        "$map>category-video>$map:fast" "$map>View Options>$map:fast" "$map>Scan Again>$map:fast" "$map>filter>$map:fast"
fi
ls ~/Library/Logs/DiagnosticReports | grep -i "inventory\|sample" && echo "It crashed."
exit 0
