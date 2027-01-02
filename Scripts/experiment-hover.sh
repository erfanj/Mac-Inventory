#!/bin/bash
# Temporary: do explanations appear when the pointer rests on something?
# Usage: experiment-hover.sh <the app>
set -u
app="$1"
results="$PWD/build/results"
mkdir -p "$results" build/Sample.app/Contents/MacOS

cat > build/sample.swift <<'S'
import SwiftUI

@main
struct Sample: App {
    var body: some Scene {
        WindowGroup {
            HStack(alignment: .top, spacing: 30) {
                VStack(alignment: .leading, spacing: 20) {
                    Button("Plain button") {}.buttonStyle(.plain).help("A plain button").accessibilityIdentifier("plain")
                    Button("Bordered button") {}.help("A bordered button").accessibilityIdentifier("bordered")
                    Text("Only text").help("Only text, really").accessibilityIdentifier("text")
                    Menu("Menu", systemImage: "line.3.horizontal.decrease.circle") { Button("Item") {} }
                        .menuStyle(.borderlessButton).labelStyle(.iconOnly).fixedSize()
                        .help("A menu").accessibilityIdentifier("menu")
                    HoverRow().accessibilityIdentifier("hover")
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Button("In a scroll view") {}.buttonStyle(.plain).help("Something in a scroll view")
                            .accessibilityIdentifier("scrolled")
                        ForEach(0..<30) { Text("Line \($0)") }
                    }
                }
            }
            .padding(40)
            .frame(width: 600, height: 400)
        }
    }
}

struct HoverRow: View {
    @State private var isHovered = false
    var body: some View {
        Button("With a background under the pointer") {}
            .buttonStyle(.plain)
            .padding(8)
            .background(.gray.opacity(isHovered ? 0.3 : 0), in: .rect(cornerRadius: 6))
            .onHover { isHovered = $0 }
            .help("With a background")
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

// hover <process> <folder for pictures> <jump or glide> <names>
setvbuf(stdout, nil, _IOLBF, 0)
let process = Int32(CommandLine.arguments[1])!
let folder = CommandLine.arguments[2]
let way = CommandLine.arguments[3]
let names = Array(CommandLine.arguments.dropFirst(4))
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
func explanation() -> String? {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let window = all.first {
        $0[kCGWindowOwnerPID as String] as? Int32 == process && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0
    }
    let bounds = window?[kCGWindowBounds as String] as? [String: Double]
    return bounds.map { "\(Int($0["Width"] ?? 0))x\(Int($0["Height"] ?? 0))" }
}
var pointer = CGPoint(x: 400, y: 20)
func send(_ point: CGPoint) {
    let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
    event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(point.x - pointer.x))
    event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(point.y - pointer.y))
    event?.post(tap: .cghidEventTap)
    pointer = point
}
func move(to point: CGPoint) {
    if way == "jump" {
        CGWarpMouseCursorPosition(point)
        for step in [-2.0, -1, 0] {
            send(CGPoint(x: point.x + step, y: point.y))
            wait(0.05)
        }
    } else {
        // Like a hand: fast at first, then slower and slower.
        let start = pointer
        for step in 1...60 {
            let left = pow(1 - Double(step) / 60, 3)
            send(CGPoint(x: point.x + (start.x - point.x) * left, y: point.y + (start.y - point.y) * left))
            wait(0.012)
        }
    }
}
func windows() -> [AXUIElement] { (get(app, "AXWindows") as? [AXUIElement] ?? []).filter { text($0, "AXRole") == "AXWindow" } }
for _ in 0..<50 where windows().isEmpty { wait(0.2) }
guard let window = windows().first else { print("no window"); exit(1) }
for name in names {
    if name.hasPrefix("press:") {
        let title = name.dropFirst(6)
        let found = find(window) { [text($0, "AXTitle"), text($0, "AXDescription")].contains(String(title)) }
        print("  press \(title): \(found.first.map { AXUIElementPerformAction($0, "AXPress" as CFString).rawValue } ?? -1)")
        wait(2)
        continue
    }
    move(to: CGPoint(x: 400, y: 14))
    for _ in 0..<20 where explanation() != nil { wait(0.1) }
    wait(0.4)
    let found = find(window) { [text($0, "AXTitle"), text($0, "AXDescription"), text($0, "AXIdentifier")].contains(name) }
    guard let element = found.last, let place = get(element, "AXPosition"), let extent = get(element, "AXSize") else {
        print("  \(name): not there")
        continue
    }
    var (point, size) = (CGPoint.zero, CGSize.zero)
    AXValueGetValue(place as! AXValue, .cgPoint, &point)
    AXValueGetValue(extent as! AXValue, .cgSize, &size)
    move(to: CGPoint(x: (point.x + size.width / 2).rounded(), y: (point.y + size.height / 2).rounded()))
    let start = Date()
    while explanation() == nil, Date().timeIntervalSince(start) < 5 { wait(0.05) }
    let seconds = String(format: "%.1f", Date().timeIntervalSince(start))
    print("  \(way) to \(name): " + (explanation().map { "appears after \(seconds) s, \($0)" } ?? "NOTHING"))
    let camera = Process()
    camera.executableURL = URL(filePath: "/usr/sbin/screencapture")
    camera.arguments = ["-x", "\(folder)/\(way) \(name).png"]
    try? camera.run()
    camera.waitUntilExit()
}
S
swiftc -parse-as-library -target arm64-apple-macos15.0 build/sample.swift -o build/Sample.app/Contents/MacOS/Sample &
swiftc -target arm64-apple-macos15.0 build/hover.swift -o build/hover &
wait
for client in "$PWD/build/hover" /bin/bash; do
    sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags) VALUES ('kTCCServiceAccessibility', '$client', 1, 2, 3, 1, 0, 'UNUSED', 0);" || true
done

try() { # <name of the executable> <folder> <way> <names>
    mkdir -p "$results/$2"
    perl -e 'alarm shift; exec @ARGV' 110 build/hover "$(pgrep -x "$1" | head -1)" "$results/$2" "${@:3}"
}
echo "######## a sample"
open -a "$PWD/build/Sample.app" --args -ApplePersistenceIgnoreState YES
sleep 4
for way in jump glide; do try Sample sample $way plain bordered text menu hover scrolled; done
pkill -x Sample
sleep 1
echo "######## the app"
home="/Users/Shared/Mac Inventory Demo Home"
open -a "$app" --args --scan "$home" -homeFolder "$home" -viewOptions standard -ApplePersistenceIgnoreState YES
sleep 6
try "Mac Inventory" app glide "View Options" filter category-video category-images press:"Clean Up" collect-xcodeBuilds suggestion-xcodeBuilds
try "Mac Inventory" app jump press:Kinds "View Options" filter category-video
exit 0
