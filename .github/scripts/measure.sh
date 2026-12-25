#!/bin/bash
# Temporary. How long do scans take?
cd "$(dirname "$0")/../.."
mkdir -p build
swift build --package-path Core -c release --product inventory 2>&1 | tail -1
swiftc -O -o build/read-like-the-original Scripts/read-like-the-original.swift
inventory=Core/.build/release/inventory
SECONDS=0

scan() {
    local label=$1 folder=$2
    shift 2
    printf '%-12s %s\n' "$label" "$("$inventory" "$folder" --temp "$@" | grep -E 'files in|scanned|TEMP' | sed 's/^ *//' | tr '\n' ';')"
}
forget() { sync; sudo purge; }

used=$(cd "$(xcode-select -p)/../.." && pwd -P)
echo "Cores: $(sysctl -n hw.perflevel0.physicalcpu), Xcode in use: $used"

echo "== Xcode, after purge"
for threads in "" 5 "" 5 ""; do
    forget
    scan "${threads:-automatic}" "$used" ${threads:+--threads $threads}
done
echo "== Xcode, again"
for threads in "" 5 "" 5; do scan "${threads:-automatic}" "$used" --runs 5 ${threads:+--threads $threads}; done
scan "1 thread" "$used" --threads 1 --runs 2
echo "du"; for run in 1 2; do (time -p du -skx "$used" > /dev/null) 2>&1 | head -1; done
echo "Like Disk Inventory X"; build/read-like-the-original "$used"
echo "($SECONDS s)"

echo "== The whole disk, after purge"
for threads in "" 5 ""; do
    forget
    scan "${threads:-automatic}" / ${threads:+--threads $threads}
done
echo "== The whole disk, again"
scan automatic / --runs 2
echo "($SECONDS s)"
