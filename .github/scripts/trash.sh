#!/bin/bash
# Temporary. Moves things to the Trash like a person would, and writes down what the app says. The argument is the app.
cd "$(dirname "$0")/../.."
out=build/trash; mkdir -p $out
echo "macOS $(sw_vers -productVersion)"
ditto -x -k "$1" build; if [ -e "build/Mac Inventory.zip" ]; then ditto -x -k "build/Mac Inventory.zip" build; fi
app="$PWD/build/Mac Inventory.app"

# "Own" is only here. "Linked" has a second name. "Cloned" has a copy. "Mixed" is half shared. "Many" is a lot of files.
demo="$HOME/Things"; mkdir -p "$demo"/{a,b,Mixed,Many}
data() { dd if=/dev/urandom of="$demo/$1" bs=1m count="$2" 2> /dev/null; }
data a/Own.bin 60; data a/Linked.bin 50; ln "$demo/a/Linked.bin" "$demo/b/Second.bin"
data a/Cloned.bin 40; cp -c "$demo/a/Cloned.bin" "$demo/b/Copy.bin"
data Mixed/Alone.bin 30; cp -c "$demo/a/Cloned.bin" "$demo/Mixed/Shared.bin"
data a/Replaced.bin 20; data a/Missing.bin 10; data a/Swapped.bin 9
python3 -c "
import os
for f in range(200):
    os.mkdir(f'$demo/Many/{f}')
    for n in range(300): open(f'$demo/Many/{f}/{n}.txt', 'w').write('x' * 5000)"

ui() { perl -e 'alarm 20; exec @ARGV' osascript -e "tell application \"System Events\" to tell process \"Mac Inventory\" to $1" 2>&1; }
shot() { sleep 0.5; screencapture -x "$out/$1.png"; }
sheet() { ui 'get {value of static texts, name of buttons} of sheet 1 of window 1'; }
pick() { ui 'keystroke "f" using command down'; sleep 0.4; ui "keystroke \"$1\""; sleep 0.9; ui 'key code 125'; sleep 0.4; }
ask() { pick "$1"; ui 'key code 51 using command down'; sleep 1.2; echo "$1: $(sheet)"; shot "$1"; }
press() { ui "click button \"$1\" of sheet 1 of window 1" > /dev/null; sleep 1.2; }
there() { if [ -e "$demo/$1" ]; then echo "  $1 is there"; else echo "  $1 is gone"; fi; }

open "$app" --args --scan "$demo"; sleep 4
shot start
for name in Own Linked Second Cloned Mixed Many; do ask $name; press Cancel; done

# Replaced and deleted after the scan.
dd if=/dev/urandom of="$demo/a/new" bs=1m count=5 2> /dev/null; mv "$demo/a/new" "$demo/a/Replaced.bin"
rm "$demo/a/Missing.bin"
ask Missing; press Cancel
ask Replaced; press "Scan Again"; shot "Scanned again"
echo "after Scan Again: $(ask Replaced)"; press Cancel
# Replaced while the dialog is open.
ask Swapped; dd if=/dev/urandom of="$demo/a/new" bs=1m count=5 2> /dev/null; mv "$demo/a/new" "$demo/a/Swapped.bin"
press "Move to Trash"; echo "after the dialog: $(sheet)"; shot "Swapped after the dialog"; press Cancel; there a/Swapped.bin
# Really moves something there, and back.
ask Linked; press "Move to Trash"; there a/Linked.bin; shot "Linked in the Trash"
ask Second; press Cancel
ui 'key code 53'; ui 'key code 53'; ui 'key code 53'; ui 'keystroke "z" using command down'; sleep 1; there a/Linked.bin; shot "Linked is back"
osascript -e 'tell application "Mac Inventory" to quit' 2>&1
ls ~/Library/Logs/DiagnosticReports | grep -i inventory; true
