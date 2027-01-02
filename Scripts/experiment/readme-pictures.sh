#!/bin/bash
# Temporary. Photographs the app with the website's sample Mac, for the README and the website.
# Usage: readme-pictures.sh <app> <folder for the pictures>
app="$(cd "$1" && pwd)"; mkdir -p "$2"; out="$(cd "$2" && pwd)"
cd "$(dirname "$0")/../.."
folder="/Users/Shared/Sample Mac"
sw_vers -productVersion
node Scripts/experiment/make-sample.mjs "$folder"; find "$folder" -type f | wc -l
swiftc -o build/window Scripts/experiment/window.swift
clang -fobjc-arc -framework Cocoa -o build/retina-display Scripts/retina-display.m && build/retina-display &
sleep 6
id="$(defaults read "$app/Contents/Info" CFBundleIdentifier)"
options='{"metric":"logical","opensPackages":false,"showsFreeSpace":false,"showsOtherSpace":false,"showsTitles":true,"order":"size","coloring":"kind"}'
defaults write "$id" viewOptions -data "$(printf %s "$options" | xxd -p | tr -d '\n')"
ask() { perl -e 'alarm 15; exec @ARGV' osascript -e "$1" 2>&1 | cut -c1-1500; }
events() { ask "tell application \"System Events\" to $1"; }
photo() { sleep 1.5; screencapture -x -o -l "$(build/window id)" "$out/$look-$1.png"; }
click() { build/window "$@"; build/window move 500 -10; }
for look in light dark; do
    events "tell appearance preferences to set dark mode to $([ $look = dark ] && echo true || echo false)"
    open "$app" --args --scan "$folder"; sleep 6
    events 'tell process "Mac Inventory" to set position of window 1 to {100, 60}'
    events 'tell process "Mac Inventory" to set size of window 1 to {1400, 861}'
    events 'tell process "Mac Inventory" to get {position, size} of window 1'
    build/window move 500 -10
    photo main
    screencapture -x "$out/$look-screen.png"
    click click 400 130; photo selected
    events 'tell process "Mac Inventory" to keystroke "0" using command down'
    events 'tell process "Mac Inventory" to keystroke "f" using command down'; sleep 0.5
    events 'tell process "Mac Inventory" to keystroke "final"'; photo search
    pkill -f "$app/Contents/MacOS/"; sleep 2
done
kill %1
ls -la "$out"
