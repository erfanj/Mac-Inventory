#!/bin/bash
# Temporary. Compares how fast this version and the published one scan.
set -u
cd "$(dirname "$0")/../.."
git worktree add -q ../before f40a442
now="$PWD/Core/.build/release/inventory"; before="$(cd ../before && pwd)/Core/.build/release/inventory"
swift build --package-path Core -c release --product inventory 2>&1 | tail -1
swift build --package-path ../before/Core -c release --product inventory 2>&1 | tail -1
xcode="$(dirname "$(dirname "$(xcode-select -p)")")"
"$before" "$xcode" | sed -n 3p; "$now" "$xcode" | sed -n 3p
for round in 1 2 3 4; do
    for version in before now; do
        echo "$round $version, again: $("${!version}" "$xcode" --runs 7 | sed -n 4p)"
    done
done
for round in 1 2 3 4; do
    for version in before now; do
        sudo purge; echo "$round $version, first time: $("${!version}" "$xcode" | sed -n 4p)"
    done
done
for version in before now before now; do echo "$version, whole disk: $("${!version}" / | sed -n 2,4p | tr '\n' ' ')"; done
