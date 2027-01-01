#!/bin/bash
# Temporary: finds out how macOS behaves. Usage: run.sh <folder for the results>
results="$1"; mkdir -p "$results"; here="$(cd "$(dirname "$0")" && pwd)"
say() { echo; echo "=== $*"; }
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }

say "Sorting names"
swiftc -O -swift-version 5 -o "$results/sorting" "$here/sorting.swift" 2>&1 | grep error | head
limit 120 "$results/sorting"; rm -f "$results/sorting"

mkdir -p ~/several/{One,Two,Three,Four,Five}
for variant in PLAIN METHOD EVENT LATER; do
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
