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
install() {
    rm -rf "$app"
    defaults delete $id 2> /dev/null
    hdiutil attach -quiet -nobrowse -mountpoint /tmp/disk /tmp/1.dmg
    ditto "/tmp/disk/Mac Inventory Test.app" "$app"
    hdiutil detach -quiet /tmp/disk
}
press() { # press <button>, as soon as it's there
    for _ in $(seq 30); do
        osascript -e "tell application \"System Events\" to tell process \"Mac Inventory\" to click (first button of (first window whose name is not \"Mac Inventory\") whose name is \"$1\")" 2> /dev/null && return
        sleep 1
    done
    echo "There's no button called $1"
}
updated() { # updated <how>
    for _ in $(seq 30); do [ "$(version)" = 2 ] && break; sleep 1; done
    if [ "$(version)" = 2 ] && codesign --verify --deep --strict "$app"; then echo "PASS  $1"; else echo "FAIL  $1"; failed=1; fi
}
failed=0

install
open "$app"; sleep 6
menu "Settings…"; sleep 2
screencapture -x /tmp/update-test-1-settings.png
osascript -e 'tell application "System Events" to keystroke "w" using command down'
menu "Check for Updates…"; sleep 5
screencapture -x /tmp/update-test-2-found.png
press "Install Update"
sleep 8
screencapture -x /tmp/update-test-3-ready.png
press "Install and Relaunch"
updated "Check for Updates, Install Update"
sleep 6
pgrep -f "$app/Contents/MacOS" > /dev/null && echo "PASS  opens again by itself" || { echo "FAIL  opens again by itself"; failed=1; }
screencapture -x /tmp/update-test-4-relaunched.png
pkill -f "$app/Contents/MacOS"; sleep 2

install
open "$app"; sleep 6
menu "Settings…"; sleep 2
# The switch for automatic updates is the second one.
osascript -e 'tell application "System Events" to tell process "Mac Inventory" to click checkbox 1 of group 2 of scroll area 1 of group 1 of window 1' ||
    osascript -e 'tell application "System Events" to tell process "Mac Inventory" to get entire contents of window 1'
sleep 1; screencapture -x /tmp/update-test-5-switched-on.png
defaults read $id
for _ in $(seq 40); do pgrep -f "$id.*Autoupdate" > /dev/null && break; sleep 1; done
sleep 3
osascript -e "tell application id \"$id\" to quit"
updated "Update automatically, then quit"
open "$app"; sleep 5
menu "About Mac Inventory"; sleep 2
screencapture -x /tmp/update-test-6-after.png
exit $failed
