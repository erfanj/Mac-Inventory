#!/bin/bash
# Temporary. What does the About panel look like? The argument is the zipped app.
cd "$(dirname "$0")/../.."
mkdir -p build/about
sw_vers -productVersion
ditto -x -k "$1" build
if [ -e "build/Mac Inventory.zip" ]; then ditto -x -k "build/Mac Inventory.zip" build; fi
app="$PWD/build/Mac Inventory.app"
clang -fobjc-arc -framework Cocoa -o build/retina-display .github/scripts/retina-display.m && build/retina-display &
sleep 5
ask() { perl -e 'alarm 15; exec @ARGV' osascript -e "$1" 2>&1 | cut -c1-1500; }
app_process='tell application "System Events" to tell process "Mac Inventory"'
menu='menu bar item "Mac Inventory" of menu bar 1'
for look in light dark; do
    ask "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ $look = dark ] && echo true || echo false)"
    open "$app"; sleep 4
    ask "$app_process to click $menu"; sleep 1; screencapture -x "build/about/$look-menu.png"
    ask "$app_process to click menu item \"About Mac Inventory\" of menu 1 of $menu"; sleep 2
    screencapture -x "build/about/$look-about.png"
    ask "$app_process to get {role, subrole, title, size} of every window"
    ask "$app_process to get value of every static text of window 1"
    ask "$app_process to get value of every text area of every scroll area of window 1"
    ask 'tell application "Mac Inventory" to quit'; sleep 2
done
kill %1
