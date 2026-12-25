#!/bin/bash
# Temporary. Do the newest changes work on an older system? The argument is the zipped app.
cd "$(dirname "$0")/../.."
mkdir -p build/older
sw_vers -productVersion
demo="/Users/Shared/Mac Inventory Demo"
swift Scripts/make-demo-folder.swift "$demo" | tail -1
ditto -x -k "$1" build
if [ -e "build/Mac Inventory.zip" ]; then ditto -x -k "build/Mac Inventory.zip" build; fi
app="$PWD/build/Mac Inventory.app"
log stream --level debug --style compact --predicate 'subsystem == "io.github.erfanj.MacInventory"' \
    > build/older/messages.log 2>&1 &

events() { perl -e 'alarm 10; exec @ARGV' osascript -e "tell application \"System Events\" to $1" 2>&1; }
key() { events "key code $1"; sleep 1; }
shot() { screencapture -x "build/older/$1.png"; echo "$1: $(pgrep -f "Contents/MacOS/Mac Inventory" | wc -l | tr -d ' ') running"; }
stop() { osascript -e 'tell application "Mac Inventory" to quit' 2>&1; sleep 1; }

for variant in NO YES; do
    open "$app" --args --scan "$demo" -tempKeepsLoop $variant; sleep 4
    key 124; events 'keystroke "=" using command down'; sleep 1; shot "$variant-1-zoomed"
    key 53; key 53
    for tab in 1 2 3; do key 48; events 'keystroke "b"'; sleep 1; shot "$variant-2-tab-$tab"; done
    stop
done
open "$app" --args --scan /; sleep 3; shot 3-scanning; key 53; shot 4-stopped; stop
kill %1
ls ~/Library/Logs/DiagnosticReports | grep -i "inventory"
cp ~/Library/Logs/DiagnosticReports/Mac*Inventory* build/older/ 2> /dev/null
grep -c "The map is up to date" build/older/messages.log
