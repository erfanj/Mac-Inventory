#!/bin/sh
# Compares how long Mac Inventory, "du" and the way Disk Inventory X works need to read a folder. Needs Xcode 27.
#
#     Scripts/compare-speed.sh /Applications
#
# macOS remembers what was read recently. All three are measured after a first scan, so they all profit from that.
set -eu
folder=$(cd "${1:?Which folder?}" && pwd)
cd "$(dirname "$0")/.."

mkdir -p build
swift build --package-path Core -c release --product inventory > build/compare-speed.log 2>&1 \
    || { cat build/compare-speed.log; exit 1; }
swiftc -O -o build/read-like-the-original Scripts/read-like-the-original.swift

inventory=Core/.build/release/inventory
"$inventory" "$folder" > /dev/null
echo "Mac Inventory"
"$inventory" "$folder" --runs 5 | sed -n 2,4p
echo "Mac Inventory, but with one thread"
"$inventory" "$folder" --runs 3 --threads 1 | sed -n 4p
echo "du"
time -p du -skx "$folder" > /dev/null
echo "Like Disk Inventory X"
build/read-like-the-original "$folder"
