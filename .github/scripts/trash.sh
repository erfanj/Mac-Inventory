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

# Runs the script from the standard input, but never waits longer than 20 seconds for it.
ui() { perl -e 'alarm 20; exec @ARGV' osascript - "$@" 2>&1; }
shot() { screencapture -x "$out/$1.png"; }
# Searches for something, selects what was found, presses Command-Delete, and waits up to 3 seconds for a message.
ask() {
    echo "$1: $(ui "$1" <<'SCRIPT'
on run {wanted}
    tell application "System Events" to tell process "Mac Inventory"
        keystroke "f" using command down
        delay 0.3
        keystroke wanted
        delay 0.7
        key code 125
        delay 0.2
        key code 51 using command down
        repeat 30 times
            if exists sheet 1 of window 1 then exit repeat
            delay 0.1
        end repeat
        if not (exists sheet 1 of window 1) then return "no message"
        delay 0.4
        tell sheet 1 of window 1 to return {value of static texts, name of buttons, description of buttons}
    end tell
end run
SCRIPT
    )"
    shot "${2:-$1}"
}
# Answers the message, and waits until it's gone. Not all buttons tell AppleScript their name, so this uses the keyboard.
press() {
    ui "$1" <<'SCRIPT'
on run {answer}
    tell application "System Events" to tell process "Mac Inventory"
        if answer is "Cancel" then key code 53
        if answer is "Scan Again" then key code 36
        if answer is "Move to Trash" then click button 1 of sheet 1 of window 1
        if answer is "Move to Trash, and don't ask again" then
            click checkbox 1 of sheet 1 of window 1
            delay 0.2
            click button 1 of sheet 1 of window 1
        end if
        repeat 30 times
            if not (exists sheet 1 of window 1) then exit repeat
            delay 0.1
        end repeat
        delay 0.7
        if not (exists sheet 1 of window 1) then return "  " & answer & ": closed"
        return {"  " & answer & ": there's a message", value of static texts of sheet 1 of window 1}
    end tell
end run
SCRIPT
}
undo() {
    ui <<'SCRIPT'
tell application "System Events" to tell process "Mac Inventory"
    key code 53
    delay 0.2
    key code 53
    delay 0.2
    keystroke "z" using command down
    delay 0.9
end tell
return "Undo"
SCRIPT
}
there() { for file; do if [ -e "$demo/$file" ]; then echo "  $file is there"; else echo "  $file is gone"; fi; done; }

open "$app" --args --scan "$demo"; sleep 4
shot start
for name in Own Linked Second Cloned Mixed Many; do ask $name; press Cancel; done

echo "== Replaced and deleted after the scan"
dd if=/dev/urandom of="$demo/a/new" bs=1m count=5 2> /dev/null; mv "$demo/a/new" "$demo/a/Replaced.bin"
rm "$demo/a/Missing.bin"
ask Missing; press Cancel
ask Replaced; press "Scan Again"; shot "Scanned again"
ask Replaced "Replaced after another scan"; press Cancel
echo "== Replaced while the dialog is open"
ask Swapped; dd if=/dev/urandom of="$demo/a/new" bs=1m count=5 2> /dev/null; mv "$demo/a/new" "$demo/a/Swapped.bin"
press "Move to Trash"; shot "Swapped after the dialog"; press Cancel; there a/Swapped.bin
echo "== Really moves things there, and back"
ask Linked; press "Move to Trash"; there a/Linked.bin; shot "Linked in the Trash"
ask Second "Second when Linked is in the Trash"; press Cancel
undo; there a/Linked.bin; shot "Linked is back"
ask Second "Second when Linked is back"; press Cancel
echo "== Without a question"
ask Own "Own again"; press "Move to Trash, and don't ask again"; there a/Own.bin
ask Cloned "Cloned without a question"; there a/Cloned.bin
ask Linked "Linked without a question"; there a/Linked.bin b/Second.bin
undo; undo; undo; there a/Own.bin a/Cloned.bin a/Linked.bin; shot "All back"
osascript -e 'tell application "Mac Inventory" to quit' 2>&1
ls ~/Library/Logs/DiagnosticReports | grep -i inventory; true

# Prints what the sheet of the window says, if there's one.
message() {
    ui <<'SCRIPT'
tell application "System Events" to tell process "Mac Inventory"
    if not (exists sheet 1 of window 1) then return "  no message"
    return {"  message:", value of static texts of sheet 1 of window 1, name of buttons of sheet 1 of window 1, description of buttons of sheet 1 of window 1}
end tell
SCRIPT
}
# GitHub's Macs don't protect the Trash. This starts the app without the right to do some things there.
protected() { # <what isn't allowed> <name for pictures>
    echo "== Not allowed in the Trash: $1"
    profile="(version 1)(allow default)(deny $1 (subpath \"$HOME/.Trash\"))"
    profile="$profile(deny file-read-data (literal \"$HOME/Library/Application Support/com.apple.TCC/TCC.db\"))"
    sandbox-exec -p "$profile" "$app/Contents/MacOS/Mac Inventory" --scan "$demo" > "$out/$2.log" 2>&1 &
    sleep 4
    osascript -e 'tell application "System Events" to set frontmost of process "Mac Inventory" to true'
    ask Own "$2"; there a/Own.bin
    undo; message; there a/Own.bin; shot "$2, after undoing"
    ui <<< 'tell application "System Events" to key code 53'
    osascript -e 'tell application "Mac Inventory" to quit' 2>&1; sleep 1
    mv ~/.Trash/Own*.bin "$demo/a/Own.bin" 2> /dev/null
}
protected "file-read-data" "Hidden Trash"
protected "file-read-data file-write-unlink" "Locked Trash"
