#!/bin/bash
# Uses the test version like a person would, with exactly the files that are in the "update-test" folder on GitHub.
set -uo pipefail
app="/Applications/Mac Inventory Test.app"
id=io.github.erfanj.MacInventoryTest
version() { plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"; }
menu() { osascript -e "tell application \"System Events\" to tell process \"Mac Inventory\" to click menu item \"$1\" of menu 1 of menu bar item 2 of menu bar 1"; }
sw_vers
# What's there can be a few minutes old.
for _ in $(seq 20); do
    curl -sSfL -o /tmp/1.dmg "$ADDRESS/Mac-Inventory-Test-1.dmg" && cmp /tmp/1.dmg update-test/Mac-Inventory-Test-1.dmg &&
        curl -sSfL "$ADDRESS/appcast.xml" | cmp - update-test/appcast.xml && break
    sleep 15
done
hdiutil attach -quiet -nobrowse -mountpoint /tmp/disk /tmp/1.dmg
ditto "/tmp/disk/Mac Inventory Test.app" "$app"
hdiutil detach -quiet /tmp/disk

defaults write $id SUEnableAutomaticChecks -bool false
open "$app"; sleep 6
menu "Settings…"; sleep 2
screencapture -x /tmp/update-test-settings.png
menu "Check for Updates…"; sleep 8
screencapture -x /tmp/update-test-found.png
pkill -f "$app"; sleep 2
echo "version before: $(version)"

defaults delete $id SUEnableAutomaticChecks
open "$app"
for _ in $(seq 60); do pgrep -f "$id.*Autoupdate" > /dev/null && break; sleep 1; done
sleep 3
osascript -e "tell application id \"$id\" to quit"
for _ in $(seq 30); do [ "$(version)" = 2 ] && break; sleep 1; done
echo "version after: $(version)"
codesign --verify --deep --strict "$app" && codesign -d -r- "$app"
open "$app"; sleep 5
osascript -e "tell application \"System Events\" to tell process \"Mac Inventory\" to click menu item 1 of menu 1 of menu bar item 2 of menu bar 1"
sleep 2; screencapture -x /tmp/update-test-after.png
[ "$(version)" = 2 ] && pgrep -f "$app" > /dev/null
