#!/bin/bash
# Temporary: finds out how macOS behaves. Usage: run.sh <folder for the results>
mkdir -p "$1"; results="$(cd "$1" && pwd)"; here="$(cd "$(dirname "$0")" && pwd)"
say() { echo; echo "=== $*"; }
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }

say "Opening thousands of folders in an outline view"
swiftc -O -swift-version 5 -o "$results/outline" "$here/outline.swift" 2>&1 | grep error
limit 150 "$results/outline"
rm -f "$results/outline"

say "Who does something reentrant in a table view's delegate?"
app="$(cd build && pwd)/Mac Inventory.app"
swift "$here/../make-demo-folder.swift" "/Users/Shared/Mac Inventory Demo"
mkdir -p "$results/pictures"
cat > "$results/commands" <<'LLDB'
breakpoint set -n NSLog -C "bt 60" -G true
breakpoint set -n NSLogv -C "bt 60" -G true
run
LLDB
limit 150 sudo -u "$USER" lldb --batch -s "$results/commands" -- "$app/Contents/MacOS/Mac Inventory" --self-test pictures \
    --demo "/Users/Shared/Mac Inventory Demo" --pictures "$results/pictures" -ApplePersistenceIgnoreState YES \
    > "$results/lldb.txt" 2>&1
pkill -f "$app/Contents/MacOS/"
grep -c "reentrant" "$results/lldb.txt"
grep -n "stop reason\|frame #" "$results/lldb.txt" | cut -c1-230 | head -130
ls "$results/pictures"

mkdir -p ~/several/{One,Two,Three,Four,Five}
for variant in PLAIN METHOD EVENT RESEND; do
    say "Several folders at once: $variant"
    app="$results/Probe $variant.app"
    mkdir -p "$app/Contents/MacOS"
    swiftc -swift-version 5 -parse-as-library -D "$variant" -o "$app/Contents/MacOS/Probe" "$here/probe.swift" 2>&1 | grep error
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.erfanj.Probe.$variant</string>
<key>CFBundleName</key><string>Probe $variant</string>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Folder</string><key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSItemContentTypes</key><array><string>public.folder</string></array>
</dict></array>
</dict></plist>
PLIST
    codesign -s - -f "$app" 2> /dev/null
    limit 30 open -n -a "$app" ~/several/One ~/several/Two ~/several/Three --args -ApplePersistenceIgnoreState YES
    sleep 8
    echo "-- two more while it's running" >> "$app.log"
    limit 30 open -a "$app" ~/several/Four ~/several/Five
    sleep 9
    cat "$app.log"
    pkill -f "$app/Contents/MacOS/Probe"
    rm -rf "$app" "$app.log"
done
exit 0
