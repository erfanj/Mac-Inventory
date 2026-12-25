#!/bin/bash
# Temporary. How long do scans take?
cd "$(dirname "$0")/../.."
mkdir -p build
swift build --package-path Core -c release --product inventory 2>&1 | tail -1
swiftc -O -o build/read-like-the-original Scripts/read-like-the-original.swift
inventory=Core/.build/release/inventory
xcode=$(cd "$(xcode-select -p)/../.." && pwd -P)
SECONDS=0

forget() { sync; sudo purge; }
measure() {
    local way=$1 folder=$2 runs=${3:-1} result
    case $way in
    automatic) result=$("$inventory" "$folder" --runs "$runs" | grep "scanned in") ;;
    hasty) result=$(TEMP_HASTY=1 "$inventory" "$folder" --runs "$runs" | grep "scanned in") ;;
    single) result=$("$inventory" "$folder" --runs "$runs" --threads 1 | grep "scanned in") ;;
    du) result=$( { time -p du -skx "$folder" > /dev/null 2>&1; } 2>&1 | grep real) ;;
    original) result=$(build/read-like-the-original "$folder") ;;
    esac
    echo "$way: $(echo "$result" | tr '\n' ';' | sed 's/^ *//')"
}

echo "Cores: $(sysctl -n hw.perflevel0.physicalcpu), Xcode in use: $xcode"
"$inventory" "$xcode" | head -2
for round in 1 2 3; do
    echo "== Xcode, after purge, round $round"
    for way in automatic hasty single du original; do forget; measure $way "$xcode"; done
done
for round in 4 5 6 7; do for way in hasty automatic; do forget; measure $way "$xcode"; done; done
echo "($SECONDS s)"
echo "== Xcode, again"
"$inventory" "$xcode" > /dev/null
for way in automatic hasty automatic hasty; do measure $way "$xcode" 5; done
measure single "$xcode" 3
for round in 1 2 3; do measure du "$xcode"; measure original "$xcode"; done
echo "($SECONDS s)"
echo "== The whole disk, after purge"
for round in 1 2; do forget; measure automatic /; done
echo "== The whole disk, again"
measure automatic / 3
"$inventory" / | head -2
echo "($SECONDS s)"
