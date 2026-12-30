#!/bin/bash
# Temporary. Opens the disk image like someone who has just downloaded it with Safari. The argument is the image.
cd "$(dirname "$0")/../.."
out="$PWD/build/pictures"; mkdir -p "$out"
sw_vers -productVersion
swiftc -o build/window .github/scripts/window.swift
clang -fobjc-arc -framework Cocoa -o build/retina-display .github/scripts/retina-display.m
build/retina-display & sleep 5
ask() { perl -e 'alarm 25; exec @ARGV' osascript -e "$1" 2>&1 | cut -c1-1500; }
events() { ask "tell application \"System Events\" to $1"; }
photo() { screencapture -x -o -l "$(build/window "$2" | head -1)" "$out/$1.png"; }

spctl --status; sudo spctl --global-enable; sleep 1; spctl --status
image="$HOME/Downloads/Mac-Inventory-1.0.dmg"
mkdir -p "$HOME/Downloads"; cp "$1" "$image"
xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$image"
for look in dark light; do
    events "tell appearance preferences to set dark mode to $([ $look = dark ] && echo true || echo false)"
    open "$image"; sleep 6
    photo "$look-disk" Finder; screencapture -x "$out/$look-disk-screen.png"
    ask 'tell application "Finder" to get {name, bounds} of every window'
    [ $look = dark ] && ask 'tell application "Finder" to close every window'
    sleep 1
done
ask 'tell application "Finder" to duplicate item "Mac Inventory.app" of disk "Mac Inventory" to folder "Applications" of startup disk'
app="/Applications/Mac Inventory.app"
ls -la /Applications | grep Mac; xattr -l "$app"; spctl --assess --type execute --verbose=4 "$app"
open "$app" & sleep 8
screencapture -x "$out/warning.png"
for process in CoreServicesUIAgent UserNotificationCenter; do
    events "tell process \"$process\" to get entire contents of window 1"
    events "tell process \"$process\" to get value of every static text of window 1"
done
events 'tell process "CoreServicesUIAgent" to click button "Done" of window 1'; sleep 2
open "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Security"; sleep 7
screencapture -x "$out/settings.png"
ask 'tell application "System Settings" to quit'; sleep 1
# What "Open Anyway" does needs a password. The rest is the same as after that.
xattr -d -r com.apple.quarantine "$app"
open "$app"; sleep 5; photo app "Mac Inventory"; screencapture -x "$out/app-screen.png"
events 'tell process "Mac Inventory" to get {title, size} of every window'
codesign --verify --strict --verbose=2 "$app"
defaults read "$app/Contents/Info" CFBundleShortVersionString
kill %1
ls -la "$out"
