#!/bin/bash
# Temporary. Opens the disk image like someone who has just downloaded it with Safari. The argument is the image.
cd "$(dirname "$0")/../.."
out="$PWD/build/pictures"; mkdir -p "$out"
sw_vers -productVersion
swiftc -o build/window .github/scripts/window.swift
clang -fobjc-arc -framework Cocoa -o build/retina-display .github/scripts/retina-display.m
build/retina-display & sleep 5
ask() { perl -e 'alarm 40; exec @ARGV' osascript -e "$1" 2>&1 | cut -c1-2500; }
events() { ask "tell application \"System Events\" to $1"; }
photo() { screencapture -x -o -l "$(build/window "$2" | head -1)" "$out/$1.png"; }
# Every text and button of a window: show PROCESS
show() {
    ask "tell application \"System Events\" to tell process \"$1\"
        set found to \"\"
        repeat with part in (get entire contents of window 1)
            try
                if role of part is \"AXStaticText\" then set found to found & \"text: \" & (value of part) & linefeed
                if role of part is \"AXButton\" then set found to found & \"button: \" & (name of part) & linefeed
            end try
        end repeat
        return found
    end tell"
}
press() {
    ask "tell application \"System Events\" to tell process \"$1\"
        repeat with part in (get entire contents of window 1)
            try
                if role of part is \"AXButton\" and {name of part, title of part, description of part} contains \"$2\" then
                    click part
                    return \"clicked $2\"
                end if
            end try
        end repeat
        return \"no button $2\"
    end tell"
}

spctl --status
image="$HOME/Downloads/Mac-Inventory-1.0.dmg"
mkdir -p "$HOME/Downloads"; cp "$1" "$image"
mark="0083;$(printf %x "$(date +%s)");Safari;$(uuidgen)"
xattr -w com.apple.quarantine "$mark" "$image"
for look in light dark; do
    events "tell appearance preferences to set dark mode to $([ $look = dark ] && echo true || echo false)"
    sleep 3; open "$image"; sleep 5
    photo "$look-disk" Finder
    ask 'tell application "Finder" to close every window'
done
# Finder marks what it copies from a downloaded disk image. ditto doesn't, so that's done here.
app="/Applications/Mac Inventory.app"
ditto "/Volumes/Mac Inventory/Mac Inventory.app" "$app" && xattr -w -r com.apple.quarantine "$mark" "$app"
xattr -l "$app"; spctl --assess --type execute --verbose=4 "$app"
events "tell appearance preferences to set dark mode to false"
open "$app" & sleep 7
screencapture -x "$out/warning.png"; echo "--- warning"; show CoreServicesUIAgent
press CoreServicesUIAgent Done; sleep 2
open "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Security"; sleep 5
screencapture -x "$out/settings.png"; echo "--- settings"; press "System Settings" "Open Anyway"; sleep 1
# Where the button was in the pictures, for the case that it can't be found by its name.
events "click at $2"; sleep 3
screencapture -x "$out/anyway.png"; echo "--- open anyway"; show CoreServicesUIAgent
press CoreServicesUIAgent "Open Anyway"; sleep 3
screencapture -x "$out/confirm.png"; pgrep -lf "MacOS/Mac Inventory"
# To confirm this, one needs a password. The rest is the same as after that.
killall CoreServicesUIAgent SecurityAgent "System Settings"; xattr -d -r com.apple.quarantine "$app"; sleep 1
open "$app"; sleep 5; photo app "Mac Inventory"; screencapture -x "$out/app-screen.png"; echo "--- app"
events 'tell process "Mac Inventory" to get {title, size} of every window'
codesign --verify --strict --verbose=2 "$app"
defaults read "$app/Contents/Info" CFBundleShortVersionString
kill %1
ls "$out"
