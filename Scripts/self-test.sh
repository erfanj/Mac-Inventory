#!/bin/bash
# Lets the app use itself in several ways. It's only right if it always answers, and if it shows what's really there.
# Usage: self-test.sh <app> <folder for the results> [seconds for each test]
#
# Only debug versions of the app can do this. It should have another bundle identifier than the real one. Otherwise, it
# also changes its settings.
set -uo pipefail

app="$1/Contents/MacOS/$(basename "$1" .app)"
results="$2"
seconds="${3:-40}"
demo="/Users/Shared/Mac Inventory Demo"
failures=0
mkdir -p "$results/pictures"

# Usage: try <name> <test> [arguments]
try() {
    local name="$1" status=0
    shift
    echo "== $name"
    # If even the app's own watchdog doesn't notice that it hangs, this ends it.
    perl -e 'alarm shift; exec @ARGV' 900 "$app" --self-test "$@" --seconds "$seconds" -ApplePersistenceIgnoreState YES \
        > "$results/$name.txt" 2>&1 || status=$?
    grep -E '^(passed|failed|seed|round|  )' "$results/$name.txt" | head -40
    if [ $status -ne 0 ]; then
        echo "It ended with status $status."
        failures=$((failures + 1))
    fi
}

try "lists with scroll bars" lists -AppleShowScrollBars Always
try "lists without scroll bars" lists -AppleShowScrollBars WhenScrolling
try "random use" monkey
try "random use with scroll bars" monkey -AppleShowScrollBars Always
try "a whole disk" disk
if [ -d "$demo" ]; then try "pictures" pictures --demo "$demo" --pictures "$results/pictures"; fi

# What macOS writes down when an app crashes.
cp ~/Library/Logs/DiagnosticReports/"Mac Inventory"*.ips "$results" 2> /dev/null
[ $failures -eq 0 ]
