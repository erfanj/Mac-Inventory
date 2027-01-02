#!/bin/bash
# Lets the app use itself in several ways. It's only right if it always answers, and if it shows what's really there.
# Usage: self-test.sh <app> <folder for the results> [tests]
#
# Without any names, this runs all tests: lists crowd trash windows quit monkey disk pictures. If a test only fails
# sometimes, name it as many times as it should run.
#
# Only debug versions of the app can do this. It should have another bundle identifier than the real one. Otherwise, it
# also changes its settings.
set -uo pipefail

app="$(cd "$1" && pwd)"
mkdir -p "$2/pictures"
results="$(cd "$2" && pwd)"
shift 2
[ $# -gt 0 ] || set -- lists crowd trash windows quit monkey disk pictures
demo="/Users/Shared/Mac Inventory Demo"
start="$(mktemp)"
failures=0
# What the app is opened with.
places=()

# Usage: try <name> <test> [arguments]
try() {
    local name="$1" number=1
    while [ -e "$results/$name.txt" ]; do
        number=$((number + 1))
        name="$1 $number"
    done
    local output="$results/$name.txt"
    echo "== $name"
    shift
    # Opened like this, its window is the active one. If even its own watchdog doesn't notice that it hangs, this ends it.
    perl -e 'alarm shift; exec @ARGV' 900 \
        open -n -W -a "$app" ${places[@]+"${places[@]}"} \
        --args --self-test "$@" --seconds 40 --output "$output"
    pkill -f "$app/Contents/MacOS/"
    grep -E '^(passed|failed|seed|round|  [^ ])' "$output" | tail -60
    if ! grep -q '^passed$' "$output"; then
        echo "It didn't pass."
        failures=$((failures + 1))
    fi
}

# Takes the pictures that the app asks for, because macOS doesn't let the app record the screen.
take_pictures() {
    local window name
    while sleep 0.2; do
        sed -n 's/^picture //p' "$results/pictures.txt" 2> /dev/null | while read -r window name; do
            [ -f "$results/pictures/$name.png" ] || screencapture -x -o -l"$window" "$results/pictures/$name.png"
        done
    done
}

for test in "$@"; do
    case "$test" in
    lists)
        try "lists with scroll bars" lists -AppleShowScrollBars Always
        try "lists without scroll bars" lists -AppleShowScrollBars WhenScrolling
        ;;
    crowd) try "very many files" crowd ;;
    trash) try "the Trash" trash ;;
    windows)
        try "several folders" windows
        places=("$results/"{One,Two,Three})
        mkdir -p "${places[@]}"
        try "several folders at the start" windows --opened "One,Two,Three"
        rmdir "${places[@]}"
        places=()
        try "several folders in tabs" windows -AppleWindowTabbingMode always
        # Like this, macOS keeps windows when an app quits, as it does when the Mac restarts.
        try "leaving the window" leave -NSQuitAlwaysKeepsWindows YES
        try "finding the window again" return -NSQuitAlwaysKeepsWindows YES
        ;;
    quit)
        try "quitting" quit
        try "quitting before a restart" quit --for restart
        try "quitting for the second time" quit --impatient YES
        try "quitting after a restart that didn't work" quit --impatient YES --for restart
        ;;
    monkey)
        try "random use" monkey
        try "random use with scroll bars" monkey -AppleShowScrollBars Always
        ;;
    disk) try "a whole disk" disk ;;
    pictures)
        [ -d "$demo" ] || continue
        # Most people have a Retina display, and GitHub's Macs don't.
        tool="$(mktemp -d)/retina-display"
        clang -fobjc-arc -framework Cocoa -o "$tool" "$(dirname "$0")/retina-display.m"
        "$tool" &
        display=$!
        sleep 4
        take_pictures &
        camera=$!
        try "pictures" pictures --demo "$demo" --pictures "$results/pictures"
        kill $camera $display 2> /dev/null
        ;;
    *)
        echo "There's no test called \"$test\"."
        failures=$((failures + 1))
        ;;
    esac
done

# What macOS writes down when an app crashes. That takes it a moment.
sleep 5
find ~/Library/Logs/DiagnosticReports -name "Mac Inventory*.ips" -newer "$start" -exec cp {} "$results" \; 2> /dev/null
if ls "$results"/*.ips > /dev/null 2>&1; then
    echo "It crashed."
    failures=$((failures + 1))
fi
[ $failures -eq 0 ]
