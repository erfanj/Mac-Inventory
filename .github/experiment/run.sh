#!/bin/bash
# Runs a variant of the app with one part at a time switched off, and tells how far each of them gets.
APP="build/DerivedData/Build/Products/Release/Mac Inventory.app/Contents/MacOS/Mac Inventory"
ID=io.github.erfanj.MacInventory
mkdir -p build/pictures

forget() {
  defaults delete $ID 2>/dev/null
  rm -rf ~/Library/Saved\ Application\ State/$ID.savedState
}

try() {
  local name=$1 off=$2; shift 2
  MI_DRIVE=build/pictures MI_NAME="$name" MI_OFF="$off" perl -e 'alarm 20; exec @ARGV' \
    "$APP" --scan "/Users/Shared/Mac Inventory Demo" "$@" > build/out.txt 2> "build/pictures/$name.log"
  printf '%-22s exit %3d  %s\n' "$name" $? "$(cat build/out.txt)"
}

defaults write com.apple.CrashReporter DialogType none
echo "== The runner's own display"
forget; try small ""; try small-again ""

echo "== A Retina display"
build/retina-display > build/display.log 2>&1 &
sleep 3; cat build/display.log
forget; try all ""; try all-again ""; try all-third ""
forget; try loop "" -NSViewLayoutFeedbackLoopDebuggingThreshold 40
log show --last 15s --style compact --info --debug \
  --predicate 'process == "Mac Inventory" AND (category CONTAINS[c] "loop" OR eventMessage CONTAINS[c] "feedback loop")' \
  > build/pictures/loop-system.log 2>&1
for part in inspector inspectorinside inspectorplace inspectorcontents inspectorwidth sidebarwidth search toolbar title \
  mapmin minwindow map pathbar background status outline insets header; do
  forget; try "no-$part" $part
done
echo "== Reasons"
grep -h "reason:" build/pictures/*.log | sort | uniq -c | cut -c1-400
