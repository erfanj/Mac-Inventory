#!/bin/bash
# Temporary. What is the app doing during the first search? The argument is the zipped app.
cd "$(dirname "$0")/../.."
out=$PWD/build/first; mkdir -p "$out"
sw_vers -productVersion; sysctl -n hw.ncpu
demo="/Users/Shared/Mac Inventory Demo"
swift Scripts/make-demo-folder.swift "$demo" | tail -1
ditto -x -k "$1" build
if [ -e "build/Mac Inventory.zip" ]; then ditto -x -k "build/Mac Inventory.zip" build; fi
app="$PWD/build/Mac Inventory.app"
log stream --level debug --style compact --predicate 'subsystem == "io.github.erfanj.MacInventory"' \
    > "$out/messages.log" 2>&1 &
stream=$!

now() { perl -MTime::HiRes=time -MPOSIX=strftime -e '$t = time; printf "%s.%03d %s\n", strftime("%H:%M:%S", localtime $t), ($t - int $t) * 1000, "@ARGV"' "$@"; }
events() { perl -e 'alarm 10; exec @ARGV' osascript -e "tell application \"System Events\" to $1" 2>&1; }

for round in 1 2 3; do
    open "$app" --args --scan "$demo"; sleep 4
    events 'keystroke "f" using command down'; sleep 1
    pid=$(pgrep -f "Contents/MacOS/Mac Inventory" | head -1)
    if [ $round != 3 ]; then sudo sample "$pid" 4 1 -file "$out/sample-$round.txt" > "$out/sample-$round.log" 2>&1 & sleep 1.5; fi
    now "before b, round $round"
    events 'keystroke "b"'
    now "after b, round $round"
    sleep 0.3; screencapture -x "$out/$round-soon.png"; now "picture, round $round"
    sleep 2.5; screencapture -x "$out/$round-later.png"
    if [ $round = 1 ]; then
        log show --last 6s --info --debug --style compact --predicate "processID == $pid" > "$out/all-messages.log" 2>&1
    fi
    osascript -e 'tell application "Mac Inventory" to quit' 2>&1; sleep 1
done
kill $stream
sudo chmod -R a+r "$out"; ls -la "$out"; cat "$out"/sample-*.log
grep "up to date" "$out/messages.log" | cut -c1-24
