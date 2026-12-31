#!/bin/bash
# Temporary. Shows which size windows have after the app was quit or stopped in different ways. The argument is the app.
cd "$(dirname "$0")/../.."
echo "macOS $(sw_vers -productVersion), closes windows when quitting: $(defaults read -g NSQuitAlwaysKeepsWindows 2>&1 | tail -1)"
mkdir -p build; ditto -x -k "$1" build; if [ -e "build/Mac Inventory.zip" ]; then ditto -x -k "build/Mac Inventory.zip" build; fi
app="$PWD/build/Mac Inventory.app"
ui() { perl -e 'alarm 20; exec @ARGV' osascript -e "tell application \"System Events\" to tell process \"Mac Inventory\" to $1" 2>&1; }
show() {
    echo "$1: $(ui 'get {value of attribute "AXIdentifier", size, position} of windows')"
    defaults read io.github.erfanj.MacInventory 2> /dev/null | grep "NSWindow Frame SwiftUI" | sed 's/^ */    saved: /'
}
start() { open "$app"; sleep 2.5; }
quit() { ui 'keystroke "q" using command down'; sleep 1.5; }
stop() { pkill -9 -x "Mac Inventory"; sleep 1; }
key() { ui "keystroke \"$1\" using command down"; sleep 1; }
resize() { ui "set size of window 1 to {$1, $2}"; sleep 0.5; }

start; show "first start"; resize 900 600; show "900 x 600"
quit; start; show "after quitting"
key n; show "with a second window"; resize 950 620; show "the second one is 950 x 620"
key w; show "the second one is closed"
quit; start; show "after quitting"
key n; ui 'set frontmost to true'; key '`'; key w; show "the first one is closed"; resize 1000 640; show "the other one is 1000 x 640"
quit; start; show "after quitting"
stop; start; show "after it was stopped by force"
key n; key w; show "a second one was opened and closed"; stop; start; show "after it was stopped by force"
resize 880 560; quit; start; show "880 x 560, and after quitting"
quit
