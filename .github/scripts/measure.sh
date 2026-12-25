#!/bin/bash
# Temporary. How many threads are best when macOS hasn't read a folder recently?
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
find /Applications -maxdepth 1 -name 'Xcode*' -exec ls -ld {} + | cut -c1-160

echo "== Never read since this Mac started"
number=0
while read -r app; do
    [ "$app" = "$used" ] && continue
    number=$((number + 1))
    if [ $((number % 2)) = 1 ]; then scan "5 threads" "$app" --threads 5; else scan automatic "$app"; fi
done < <(find /Applications -maxdepth 1 -type d -name 'Xcode*' | sort)
echo "($SECONDS s)"

echo "== After purge"
for threads in 5 10 16 24 "" 5 10 16 24 ""; do
    forget
    scan "${threads:-automatic}" "$used" ${threads:+--threads $threads}
done
echo "($SECONDS s)"
forget
/usr/bin/time -l "$inventory" "$used" --threads 5 --temp 2>&1 | grep -E "scanned|TEMP|real|block input|context switches"
forget
scan "1 thread" "$used" --threads 1
forget
echo "du"; (time -p du -skx "$used" > /dev/null) 2>&1 | head -1
forget
echo "Like Disk Inventory X"; build/read-like-the-original "$used"
echo "($SECONDS s)"

echo "== In memory"
for threads in 5 8 16 ""; do scan "${threads:-automatic}" "$used" --runs 5 ${threads:+--threads $threads}; done
echo "($SECONDS s)"
forget
