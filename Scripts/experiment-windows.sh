#!/bin/bash
# Temporary: where are windows that macOS brings back, who puts them there, and what helps?
# Usage: experiment-windows.sh <the app with the log> samples|<numbers of the fixes to try>
set -u
results="$PWD/build/results"
work="$PWD/build/work"
mkdir -p "$results" "$work"
source="$1"
shift

cat > build/tool.swift <<'S'
import AppKit
import ApplicationServices

let id = ProcessInfo.processInfo.environment["APP_ID"]!
func apps() -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: id) }
func wait(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
func frames() -> [String] {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let processes = Set(apps().map(\.processIdentifier))
    return windows.filter {
        processes.contains($0[kCGWindowOwnerPID as String] as? Int32 ?? 0) && $0[kCGWindowLayer as String] as? Int == 0
            && ($0[kCGWindowBounds as String] as? [String: Double])?["Height"] ?? 0 > 100
    }.map {
        let bounds = $0[kCGWindowBounds as String] as? [String: Double] ?? [:]
        return ["X", "Y", "Width", "Height"].map { String(Int(bounds[$0] ?? -1)) }.joined(separator: " ")
    }
}
func elements() -> [AXUIElement] {
    apps().flatMap { app -> [AXUIElement] in
        var windows: AnyObject?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), "AXWindows" as CFString, &windows)
        return windows as? [AXUIElement] ?? []
    }
}
switch CommandLine.arguments[1] {
case "quit":
    let all = apps()
    for app in all { app.terminate() }
    for _ in 0..<100 where all.contains(where: { !$0.isTerminated }) { wait(0.1) }
    if all.contains(where: { !$0.isTerminated }) { print("IT DOESN'T QUIT") }
    wait(0.3)
case "place":
    // place <number of the window> <x> <y> <width> <height>
    let numbers = CommandLine.arguments.dropFirst(2).compactMap { Double($0) }
    let windows = elements()
    guard windows.count > Int(numbers[0]) else { print("no window, trusted \(AXIsProcessTrusted())"); break }
    let window = windows[Int(numbers[0])]
    var (point, size) = (CGPoint(x: numbers[1], y: numbers[2]), CGSize(width: numbers[3], height: numbers[4]))
    let results = [
        AXUIElementSetAttributeValue(window, "AXSize" as CFString, AXValueCreate(.cgSize, &size)!),
        AXUIElementSetAttributeValue(window, "AXPosition" as CFString, AXValueCreate(.cgPoint, &point)!),
    ]
    if results.contains(where: { $0 != .success }) { print("couldn't move it: \(results.map(\.rawValue))") }
case "drag":
    // drag <narrower by> <lower by> <to the right by> <down by>: first the corner, then the toolbar, like a person.
    let numbers = CommandLine.arguments.dropFirst(2).compactMap { Double($0) }
    func post(_ type: CGEventType, _ point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        wait(0.015)
    }
    func drag(from start: CGPoint, by distance: CGSize) {
        post(.mouseMoved, CGPoint(x: start.x - 3, y: start.y - 3))
        post(.mouseMoved, start)
        wait(0.2)
        post(.leftMouseDown, start)
        for step in 1...20 {
            let part = Double(step) / 20
            post(.leftMouseDragged, CGPoint(x: start.x + distance.width * part, y: start.y + distance.height * part))
        }
        wait(0.1)
        post(.leftMouseUp, CGPoint(x: start.x + distance.width, y: start.y + distance.height))
        wait(0.5)
    }
    func frame() -> CGRect {
        let numbers = (frames().first ?? "").split(separator: " ").compactMap { Double($0) }
        return numbers.count == 4 ? CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]) : .zero
    }
    let before = frame()
    drag(from: CGPoint(x: before.maxX - 2, y: before.maxY - 2), by: CGSize(width: -numbers[0], height: -numbers[1]))
    let middle = frame()
    // There's nothing to click on between the title and the buttons, or to the right of the last button of a sample.
    drag(from: CGPoint(x: middle.minX + 200, y: middle.minY + 8), by: CGSize(width: numbers[2], height: numbers[3]))
    if frame() == before { print("it didn't move") }
case "fullscreen":
    guard let window = elements().first else { print("no window"); break }
    let result = AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, true as CFBoolean)
    if result != .success { print("couldn't make it fill the screen: \(result.rawValue)") }
    wait(2.5)
default: break
}
if ["windows", "place", "drag", "fullscreen"].contains(CommandLine.arguments[1]) {
    // Wait for the window, and until it stays where it is.
    var (last, same) = ([String](), 0)
    for _ in 0..<80 {
        wait(0.1)
        let now = frames()
        same = now == last && !now.isEmpty ? same + 1 : 0
        last = now
        if same == 12 { break }
    }
    print(last.isEmpty ? "NO WINDOW" : last.joined(separator: " | "))
}
S
swiftc build/tool.swift -o build/tool
for client in "$PWD/build/tool" /bin/bash; do
    sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags) VALUES ('kTCCServiceAccessibility', '$client', 1, 2, 3, 1, 0, 'UNUSED', 0);" || true
done
keep() { defaults write -g NSQuitAlwaysKeepsWindows -bool "$1"; }
start() { # <app> …
    open -a "$@"
    build/tool windows
}

if [ "$1" = samples ]; then
    cat > build/sample.swift <<'S'
import SwiftUI

#if DELEGATE
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {}
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }
}
#endif

struct SampleView: View {
    var body: some View {
        #if SPLIT
        NavigationSplitView { List { Text("Sidebar") } } detail: { Color.blue.opacity(0.2) }.modifier(Parts())
        #else
        Color.blue.opacity(0.2).modifier(Parts())
        #endif
    }
}

struct Parts: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(minWidth: 860, minHeight: 540)
            #if EVENTS
            .onOpenURL { _ in }
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            #endif
    }
}

@main
struct Sample: App {
    #if DELEGATE
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    #endif
    var body: some Scene {
        WindowGroup { SampleView() }
            #if SIZE
            .defaultSize(width: 1240, height: 800)
            #endif
    }
}
S
    number=0
    for flags in "SIZE" "SIZE SPLIT EVENTS DELEGATE"; do
        number=$((number + 1))
        export APP_ID="io.github.erfanj.WindowSample$number"
        app="$work/Sample$number.app"
        mkdir -p "$app/Contents/MacOS"
        # shellcheck disable=SC2086
        swiftc -parse-as-library -target arm64-apple-macos15.0 $(for flag in $flags; do echo "-D $flag"; done) build/sample.swift \
            -o "$app/Contents/MacOS/Sample$number" || continue
        cat > "$app/Contents/Info.plist" <<S
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Sample$number</string>
<key>CFBundleIdentifier</key><string>$APP_ID</string>
<key>CFBundleName</key><string>Sample $number</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
S
        codesign --force --sign - "$app" 2> /dev/null
        echo "######## sample: ${flags:-nothing special}"
        saved() { echo "      saved: $(defaults read "$APP_ID" 2> /dev/null | grep "NSWindow Frame" | sed 's/.*= *//' | tr '\n' ' ')"; }
        for keeps in false true; do
            keep $keeps
            echo "macOS keeps windows: $keeps"
            echo "  started:            $(start "$app")"; saved
            build/tool quit; saved
            echo "  started again:      $(start "$app")"; saved
            echo "  resized and moved:  $(build/tool place 0 90 80 900 600)"; saved
            sleep 2; saved
            build/tool quit; saved
            echo "  started again:      $(start "$app")"; saved
            build/tool quit; saved
            echo "  once more:          $(start "$app")"; saved
            build/tool quit
        done
        defaults read "$APP_ID"
    done
    exit 0
fi

demo="/Users/Shared/Mac Inventory Demo"
for fix in "$@"; do
    export APP_ID="io.github.erfanj.MacInventory.V$fix"
    app="$work/Mac Inventory $fix.app"
    ditto "$source" "$app"
    plutil -replace CFBundleIdentifier -string "$APP_ID" "$app/Contents/Info.plist"
    codesign --force --sign - "$app" 2> /dev/null
    echo "######## the app with fix $fix"
    keep true
    echo "macOS keeps windows"
    echo "  started:            $(start "$app")"
    echo "  resized and moved:  $(build/tool place 0 90 80 900 600)"
    build/tool quit
    echo "  started again:      $(start "$app")"
    build/tool quit
    echo "  once more:          $(start "$app")"
    build/tool quit
    cp "/tmp/windows-$fix.log" "$results/log $fix, first part.txt"
    echo "  two folders:        $(start "$app" "$demo" "$demo Home")"
    echo "  one of them moved:  $(build/tool place 0 60 120 870 560)"
    build/tool quit
    echo "  started again:      $(start "$app")"
    screencapture -x "$results/$fix after two.png"
    build/tool quit
    echo "  fills the screen:   $(start "$app" > /dev/null; build/tool fullscreen)"
    build/tool quit
    echo "  started again:      $(start "$app")"
    screencapture -x "$results/$fix after full screen.png"
    build/tool quit
    keep false
    echo "macOS doesn't keep windows"
    echo "  started:            $(start "$app")"
    echo "  resized and moved:  $(build/tool place 0 100 90 920 580)"
    build/tool quit
    echo "  started again:      $(start "$app")"
    build/tool quit
    echo "  fills the screen:   $(start "$app" > /dev/null; build/tool fullscreen)"
    build/tool quit
    echo "  started again:      $(start "$app")"
    build/tool quit
    key=$(defaults read "$APP_ID" | sed -n 's/^ *"\(NSWindow Frame SwiftUI[^"]*\)".*/\1/p' | head -1)
    echo "  saved as \"$key\""
    for frame in "300 200 2100 1200 0 0 2560 1415 " "2000 400 1240 800 1024 0 2560 1415 " "-1800 300 1240 800 -2560 0 2560 1415 "; do
        defaults write "$APP_ID" "$key" "$frame"
        sleep 0.5
        echo "  was at $frame: $(start "$app")"
        build/tool quit
    done
    cp "/tmp/windows-$fix.log" "$results/log $fix.txt"
done
ls ~/Library/Logs/DiagnosticReports | grep -i "inventory\|sample" && echo "It crashed."
exit 0
