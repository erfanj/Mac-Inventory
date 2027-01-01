#!/bin/bash
# Lets the app use itself in several ways. It's only right if it always answers, and if it shows what's really there.
# Usage: self-test.sh <app> <folder for the results> [seconds for each test]
#
# Only debug versions of the app can do this. It should have another bundle identifier than the real one. Otherwise, it
# also changes its settings.
set -uo pipefail

app="$(cd "$1" && pwd)"
mkdir -p "$2/pictures"
results="$(cd "$2" && pwd)"
seconds="${3:-40}"
demo="/Users/Shared/Mac Inventory Demo"
failures=0

# Usage: try <name> <test> [arguments]
try() {
    local output="$results/$1.txt"
    echo "== $1"
    shift
    # Opened like this, its window is the active one. If even its own watchdog doesn't notice that it hangs, this ends it.
    perl -e 'alarm shift; exec @ARGV' 900 \
        open -n -W "$app" --args --self-test "$@" --seconds "$seconds" --output "$output" -ApplePersistenceIgnoreState YES
    pkill -f "$app/Contents/MacOS/"
    grep -E '^(passed|failed|seed|round|  [^ ])' "$output" | tail -60
    if ! grep -q '^passed$' "$output"; then
        echo "It didn't pass."
        failures=$((failures + 1))
    fi
}

try "lists with scroll bars" lists -AppleShowScrollBars Always
try "lists without scroll bars" lists -AppleShowScrollBars WhenScrolling
try "very many files" crowd
try "the Trash" trash
try "random use" monkey
try "random use with scroll bars" monkey -AppleShowScrollBars Always
try "a whole disk" disk
if [ -d "$demo" ]; then try "pictures" pictures --demo "$demo" --pictures "$results/pictures"; fi

# What macOS writes down when an app crashes.
cp ~/Library/Logs/DiagnosticReports/"Mac Inventory"*.ips "$results" 2> /dev/null
[ $failures -eq 0 ]
