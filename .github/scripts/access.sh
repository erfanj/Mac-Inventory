#!/bin/bash
# Temporary. Starts the app with different rights, and looks whether it notices. The argument is the app.
cd "$(dirname "$0")/../.."
out=build/access; mkdir -p $out
echo "macOS $(sw_vers -productVersion)"
ditto -x -k "$1" build; if [ -e "build/Mac Inventory.zip" ]; then ditto -x -k "build/Mac Inventory.zip" build; fi
app="$PWD/build/Mac Inventory.app"
file="/Library/Application Support/com.apple.TCC/TCC.db"
for f in "$file" "$HOME$file"; do ls -leO "$f"; if [ -r "$f" ]; then echo "  can be read by $(id -un)"; else echo "  can't be read by $(id -un)"; fi; done
ui() { perl -e 'alarm 20; exec @ARGV' osascript - "$@" 2>&1; }

start() { # <name> <rules> [arguments]
    name=$1; rules=$2; shift 2
    echo "== $name"
    sandbox-exec -p "(version 1)(allow default)$rules" "$app/Contents/MacOS/Mac Inventory" -ApplePersistenceIgnoreState YES "$@" > "$out/$name.log" 2>&1 &
    sleep 4
    osascript -e 'tell application "System Events" to set frontmost of process "Mac Inventory" to true'
    sleep 0.5; screencapture -x "$out/$name.png"
}
quit() { osascript -e 'tell application "Mac Inventory" to quit' 2>&1; sleep 1; }
settings() {
    ui <<'S'
tell application "System Events" to tell process "Mac Inventory"
    set theHint to false
    repeat with theItem in entire contents of window 1
        try
            if value of theItem starts with "Allow Full Disk Access" then set theHint to true
        end try
    end repeat
    keystroke "," using command down
    delay 1.5
    set theState to ""
    repeat with theItem in entire contents of window 1
        try
            if value of theItem is in {"On", "Off"} then set theState to value of theItem
        end try
        try
            if description of theItem is in {"On", "Off"} then set theState to description of theItem
        end try
    end repeat
    return "  hint on the start screen: " & theHint & ", settings say: " & theState
end tell
S
    screencapture -x "$out/$name, settings.png"
}
system="(deny file-read-data (literal \"$file\"))"; home="(deny file-read-data (literal \"$HOME$file\"))"
start "Everything allowed" ""; settings; quit
start "Nothing allowed" "$system$home"; settings; quit
start "Only the file in the home folder is locked" "$home"; settings; quit
mv "$HOME$file" "$HOME$file.away" 2> /dev/null
start "No file in the home folder, nothing allowed" "$system"; settings; quit
start "No file in the home folder, everything allowed" ""; settings; quit
mv "$HOME$file.away" "$HOME$file" 2> /dev/null

demo="$HOME/Things"; mkdir -p "$demo"; dd if=/dev/urandom of="$demo/Own.bin" bs=1m count=60 2> /dev/null
defaults write io.github.erfanj.MacInventory confirmsTrash -bool false
start "Locked Trash" "$system(deny file-read-data file-write-unlink (subpath \"$HOME/.Trash\"))" --scan "$demo"
ui <<'S'
tell application "System Events" to tell process "Mac Inventory"
    keystroke "f" using command down
    delay 0.3
    keystroke "Own"
    delay 0.7
    key code 125
    delay 0.2
    key code 51 using command down
    delay 1.5
    key code 53
    delay 0.2
    key code 53
    delay 0.2
    keystroke "z" using command down
    delay 1.5
    if not (exists sheet 1 of window 1) then return "  no message"
    return {"  message:", value of static texts of sheet 1 of window 1, name of buttons of sheet 1 of window 1}
end tell
S
screencapture -x "$out/Locked Trash, message.png"
ui <<'S'
tell application "System Events" to tell process "Mac Inventory" to key code 36
delay 3
tell application "System Events" to return "  then: " & name of first process whose frontmost is true
S
screencapture -x "$out/Locked Trash, settings.png"; quit
