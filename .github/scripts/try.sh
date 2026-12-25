#!/bin/bash
# Temporary. Does the finished app work on an older system? The argument is the zipped app.
cd "$(dirname "$0")/../.."
mkdir -p build/older
sw_vers -productVersion; sysctl -n machdep.cpu.brand_string
system_profiler SPDisplaysDataType | grep -E "Resolution|Metal|Chipset"
demo="/Users/Shared/Mac Inventory Demo"
swift Scripts/make-demo-folder.swift "$demo" | tail -1
ditto -x -k "$1" build
if [ -e "build/Mac Inventory.zip" ]; then ditto -x -k "build/Mac Inventory.zip" build; fi
app="$PWD/build/Mac Inventory.app"
log stream --level debug --style compact --predicate 'subsystem == "io.github.erfanj.MacInventory"' \
    > build/older/messages.log 2>&1 &

events() { perl -e 'alarm 10; exec @ARGV' osascript -e "tell application \"System Events\" to $1" 2>&1; }
shot() { screencapture -x "build/older/$1.png"; echo "$1: $(pgrep -f "Contents/MacOS/Mac Inventory" | wc -l | tr -d ' ') running"; }
stop() { osascript -e 'tell application "Mac Inventory" to quit' 2>&1; sleep 1; }

open "$app"; sleep 4; shot start; stop
open "$app" --args --scan "$demo"; sleep 4; shot demo
events 'key code 124'; sleep 1; shot selected
events 'keystroke "=" using command down'; sleep 2; shot zoomed
events 'keystroke "f" using command down'; events 'keystroke "invoice"'; sleep 1; shot search; stop
open "$app" --args --scan /; sleep 4; shot scanning
pid=$(pgrep -f "Contents/MacOS/Mac Inventory" | head -1)
for second in $(seq 70); do
    sleep 1
    busy=$(ps -o %cpu= -p "$pid" | cut -d. -f1 | tr -d ' ')
    [ "${busy:-0}" -lt 40 ] && break
done
echo "The whole disk took about $((second + 4)) s"
shot disk; stop
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'
open "$app" --args --scan "$demo"; sleep 4; shot dark; stop
kill %1
ls ~/Library/Logs/DiagnosticReports | grep -i "inventory"
cp ~/Library/Logs/DiagnosticReports/Mac*Inventory* build/older/ 2> /dev/null
tail -5 build/older/messages.log | cut -c1-200
grep -c "The map is up to date" build/older/messages.log
