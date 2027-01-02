#!/bin/bash
# Temporary: replaces version 1.0.1 by the new one, as people who have it will do.
set -u
id=io.github.erfanj.MacInventory
demo="/Users/Shared/Mac Inventory Demo"
app="/Applications/Mac Inventory.app"
results="$PWD/build/results"
mkdir -p "$results" build/old build/new

cat > build/tool.swift <<'S'
import AppKit

let id = "io.github.erfanj.MacInventory"
let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
if CommandLine.arguments[1] == "quit" {
    for app in apps { print("asks \(app.processIdentifier) to quit: \(app.terminate())") }
    for _ in 0..<100 where apps.contains(where: { !$0.isTerminated }) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    }
    for app in apps { print("  has quit: \(app.isTerminated)") }
} else {
    for app in apps { print("  process \(app.processIdentifier), active \(app.isActive)") }
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in windows where window[kCGWindowOwnerName as String] as? String == "Mac Inventory" {
        print("  window \(window[kCGWindowNumber as String] ?? "") layer \(window[kCGWindowLayer as String] ?? "") \(window[kCGWindowBounds as String] ?? "")".replacingOccurrences(of: "\n", with: " "))
    }
}
S
swiftc build/tool.swift -o build/tool

picture() {
    screencapture -x "$results/$1.png"
    echo "== $1"
    build/tool windows | tee "$results/$1.txt"
}
install() {
    rm -rf "$app"
    ditto "build/$1/Mac Inventory.app" "$app"
    echo "== installed $(defaults read "$app/Contents/Info" CFBundleShortVersionString)"
}

for keeps in false true; do
    name="windows kept $keeps"
    echo "######## $name"
    defaults write -g NSQuitAlwaysKeepsWindows -bool $keeps
    defaults delete $id 2> /dev/null
    rm -rf ~/Library/"Saved Application State/$id.savedState"
    install old
    # As if someone had chosen something else than the standard.
    options='{"metric":"logical","opensPackages":true,"showsFreeSpace":false,"showsOtherSpace":false,"showsTitles":false,"order":"name"}'
    defaults write $id viewOptions -data "$(printf '%s' "$options" | xxd -p | tr -d '\n')"
    defaults write $id inspectorTab largest
    defaults write $id confirmsTrash -bool false
    open -a "$app" "$demo"
    sleep 7
    picture "$name 1 old with a scan"
    build/tool quit
    sleep 1
    ls ~/Library/"Saved Application State" 2> /dev/null | grep -i inventory
    defaults read $id > "$results/$name settings of the old version.txt"
    install new
    open -a "$app"
    sleep 6
    picture "$name 2 new"
    open -a "$app" "$demo"
    sleep 7
    picture "$name 3 new with a scan"
    build/tool quit
    sleep 1
    defaults read $id > "$results/$name settings of the new version.txt"
    open -a "$app"
    sleep 5
    picture "$name 4 new again"
    build/tool quit
    diff "$results/$name settings of the old version.txt" "$results/$name settings of the new version.txt"
done
sleep 4
ls ~/Library/Logs/DiagnosticReports | grep -i inventory && echo "It crashed."
exit 0
