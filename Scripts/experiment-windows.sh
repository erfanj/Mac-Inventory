#!/bin/bash
# Temporary: where are windows that macOS brings back?
# Usage: experiment-windows.sh <folder with apps> <names of the folders in it>
set -u
id=io.github.erfanj.MacInventory
app="/Applications/Mac Inventory.app"
apps="$1"
shift
results="$PWD/build/results"
mkdir -p "$results"

cat > build/tool.swift <<'S'
import AppKit
import ApplicationServices

let id = "io.github.erfanj.MacInventory"
let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
func wait(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
func frames() -> [String] {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.filter { $0[kCGWindowOwnerName as String] as? String == "Mac Inventory" && $0[kCGWindowLayer as String] as? Int == 0 }.map {
        let bounds = $0[kCGWindowBounds as String] as? [String: Double] ?? [:]
        return ["X", "Y", "Width", "Height"].map { String(Int(bounds[$0] ?? -1)) }.joined(separator: " ")
    }
}
switch CommandLine.arguments[1] {
case "quit":
    for app in apps { app.terminate() }
    for _ in 0..<100 where apps.contains(where: { !$0.isTerminated }) { wait(0.1) }
    if apps.contains(where: { !$0.isTerminated }) { print("IT DOESN'T QUIT") }
case "kill":
    for app in apps { app.forceTerminate() }
case "place":
    let numbers = CommandLine.arguments.dropFirst(2).compactMap { Double($0) }
    for app in apps {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var windows: AnyObject?
        AXUIElementCopyAttributeValue(element, "AXWindows" as CFString, &windows)
        guard let window = (windows as? [AXUIElement])?.first else { print("no window, trusted \(AXIsProcessTrusted())"); continue }
        var (point, size) = (CGPoint(x: numbers[0], y: numbers[1]), CGSize(width: numbers[2], height: numbers[3]))
        let results = [
            AXUIElementSetAttributeValue(window, "AXSize" as CFString, AXValueCreate(.cgSize, &size)!),
            AXUIElementSetAttributeValue(window, "AXPosition" as CFString, AXValueCreate(.cgPoint, &point)!),
        ]
        if results.contains(where: { $0 != .success }) { print("couldn't move it: \(results.map(\.rawValue))") }
    }
default: break
}
if CommandLine.arguments[1] == "windows" {
    // Wait for the window, and until it stays where it is.
    var (last, same) = ([String](), 0)
    for _ in 0..<80 {
        wait(0.1)
        let now = frames()
        same = now == last && !now.isEmpty ? same + 1 : 0
        last = now
        if same == 15 { break }
    }
    print(last.isEmpty ? "NO WINDOW" : last.joined(separator: " | "))
}
S
swiftc build/tool.swift -o build/tool
for client in "$PWD/build/tool" /bin/bash; do
    sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier, flags) VALUES ('kTCCServiceAccessibility', '$client', 1, 2, 3, 1, 0, 'UNUSED', 0);" || true
done

start() {
    open -a "$app" "$@"
    build/tool windows
}
forget() {
    defaults delete $id 2> /dev/null
    rm -rf ~/Library/"Saved Application State/$id.savedState"
}

install() {
    rm -rf "$app"
    ditto "$apps/$1/Mac Inventory.app" "$app"
}
demo="/Users/Shared/Mac Inventory Demo"

system_profiler SPDisplaysDataType | grep -i "resolution\|looks like"
for keeps in false true; do
    defaults write -g NSQuitAlwaysKeepsWindows -bool $keeps
    echo "######## macOS keeps windows: $keeps"
    install before
    forget
    echo "the old version:          $(start)"
    build/tool place 90 80 880 560
    echo "resized and moved:        $(build/tool windows)"
    build/tool quit
    find ~/Library -name "$id*.savedState" -maxdepth 7 2> /dev/null
    install after
    echo "the new version:          $(start)"
    build/tool quit
    forget
    echo "without its settings:     $(start)"
    build/tool quit
    echo "started again:            $(start)"
    build/tool place 90 80 880 560
    echo "resized and moved:        $(build/tool windows)"
    build/tool quit
    echo "started again:            $(start)"
    build/tool kill
    sleep 1
    echo "after it was ended:       $(start)"
    build/tool quit
    echo "two folders:              $(start "$demo" "$demo Home")"
    screencapture -x "$results/$keeps two folders.png"
    build/tool quit
    echo "one window after two:     $(start)"
    build/tool quit
    echo "two folders again:        $(start "$demo" "$demo Home")"
    build/tool quit
    echo "one folder after two:     $(start "$demo")"
    screencapture -x "$results/$keeps one folder.png"
    build/tool quit
done
ls ~/Library/Logs/DiagnosticReports | grep -i inventory && echo "It crashed."
exit 0
