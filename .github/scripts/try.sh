#!/bin/bash
# Temporary. Does the finished app work on an older system? The argument is the zipped app.
cd "$(dirname "$0")/../.."
mkdir -p build/older
sw_vers -productVersion; sysctl -n machdep.cpu.brand_string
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
# Hundredths of a second that the app has used the processor for.
work() { ps -o time= -p "$1" | awk -F: '{ printf "%d", ($1 * 60 + $2) * 100 }'; }

open "$app" --args --scan "$demo"; sleep 4; shot 1-demo
events 'key code 124'; sleep 1; shot 2-selected
events 'keystroke "=" using command down'; sleep 2; shot 3-zoomed
events 'keystroke "f" using command down'; events 'keystroke "invoice"'; sleep 1; shot 4-search
events 'key code 125'; sleep 1; events 'key code 125'; sleep 1; shot 5-result
events 'keystroke "f" using command down'; sleep 1; events 'key code 53'; sleep 1; shot 6-cleared
events 'key code 53'; sleep 1; events 'key code 124'; sleep 1; shot 7-map-again; stop
open "$app" --args --scan /; sleep 4; shot 8-scanning
pid=$(pgrep -f "Contents/MacOS/Mac Inventory" | head -1)
SECONDS=4; before=0; quiet=0
while [ $SECONDS -lt 120 ] && [ $quiet -lt 3 ]; do
    now=$(work "$pid"); [ $((now - before)) -lt 40 ] && quiet=$((quiet + 1)) || quiet=0
    before=$now; sleep 1
done
echo "The whole disk took about $((SECONDS - 3)) s"
shot 9-disk; stop
kill %1
ls ~/Library/Logs/DiagnosticReports | grep -i "inventory"
cp ~/Library/Logs/DiagnosticReports/Mac*Inventory* build/older/ 2> /dev/null
grep -c "The map is up to date" build/older/messages.log
