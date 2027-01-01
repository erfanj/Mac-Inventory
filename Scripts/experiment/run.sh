#!/bin/bash
# Temporary: finds out how macOS behaves. Usage: run.sh <folder for the results>
results="$1"; mkdir -p "$results"; here="$(cd "$(dirname "$0")" && pwd)"
say() { echo; echo "=== $*"; }
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }

say "Folders in the home folder"
ls -lde ~ ~/Desktop ~/Documents ~/Downloads ~/Library ~/Movies ~/Library/Caches ~/Library/Developer /Applications /Library /Users 2>&1

say "Sorting names"
swiftc -O -swift-version 5 -o "$results/sorting" "$here/sorting.swift" 2>&1 | grep error | head
limit 120 "$results/sorting"; rm -f "$results/sorting"

say "What the Trash does"
w="$HOME/recycle test"; mkdir -p "$w"
mkdir -p "$w/read-only/inside" && echo 1 > "$w/read-only/inside/file" && chmod -R a-w "$w/read-only"
mkdir -p "$w/deny" && echo 1 > "$w/deny/file" && chmod +a "everyone deny delete" "$w/deny"
echo 1 > "$w/locked" && chflags uchg "$w/locked"
echo 1 > "$w/plain"
sudo mkdir -p "$w/root" && echo 1 | sudo tee "$w/root/file" > /dev/null
echo 1 > ~/.Trash/"already there.txt"
swiftc -o "$results/recycle" "$here/recycle.swift" 2>&1 | head
limit 200 "$results/recycle" "$w/plain" "$w/read-only" "$w/deny" "$w/locked" "$w/root" "$HOME/.Trash/already there.txt" "$w/missing" ~/Movies 2>&1
ls -la ~/.Trash | head -20; ls -la ~/Movies 2>&1 | head -3
sudo mkdir -p "/Applications/Root Test.app/Contents" && sudo chown -R root:wheel "/Applications/Root Test.app"
(sleep 9; screencapture -x "$results/root app.png") &
limit 60 "$results/recycle" "/Applications/Root Test.app"; wait; ls -d "/Applications/Root Test.app"
rm "$results/recycle"

say "A server that stops answering"
export="/Users/Shared/export"; mkdir -p "$export/folder"; for i in 1 2 3; do head -c 1000000 /dev/urandom > "$export/folder/$i.bin"; done
echo "$export -alldirs -mapall=$(id -u):$(id -g) localhost 127.0.0.1" | sudo tee /etc/exports > /dev/null
sudo nfsd enable; sudo nfsd start; sleep 3; sudo nfsd checkexports; showmount -e localhost
sudo mkdir -p /Volumes/Server
limit 60 sudo mount -t nfs -o vers=3,tcp,resvport,intr localhost:$export /Volumes/Server; mount | grep -i server
ls /Volumes/Server/folder
printf 'block drop quick on lo0 proto tcp from any port 2049 to any\nblock drop quick on lo0 proto tcp from any to any port 2049\n' | sudo pfctl -ef - 2>&1 | tail -2
limit 5 ls /Volumes/Server/folder; echo "ls ended with $? (142 means it didn't answer)"
tool="$(ls -d Core/.build/release/inventory 2> /dev/null)"
for place in /Volumes /Users/Shared /; do
    start=$(date +%s); limit 240 "$tool" "$place" > "$results/tool.txt" 2>&1; echo "inventory $place ended with $? after $(($(date +%s) - start)) s"; head -3 "$results/tool.txt"
done
if [ -d "build/Mac Inventory.app" ]; then
    start=$(date +%s)
    limit 120 "build/Mac Inventory.app/Contents/MacOS/Mac Inventory" --self-test start -ApplePersistenceIgnoreState YES 2>&1 | head -40
    echo "The app ended after $(($(date +%s) - start)) s"
fi
sudo pfctl -d 2>&1 | tail -1; sleep 2; limit 30 sudo umount -f /Volumes/Server; mount | grep -i server

say "Several folders at once"
mkdir -p ~/several/{One,Two,Three}; for f in One Two Three; do head -c 3000000 /dev/urandom > ~/several/$f/$f.bin; done
open -n -a "$PWD/build/Mac Inventory.app" ~/several/One ~/several/Two ~/several/Three --args -ApplePersistenceIgnoreState YES
sleep 8; screencapture -x "$results/several folders.png"
osascript -e 'tell application "System Events" to get {name, position} of every window of process "Mac Inventory"' 2>&1
pkill -f "$PWD/build/Mac Inventory.app"

say "Settings"
n=0
for pane in "com.apple.settings.Storage" "com.apple.Time-Machine-Settings.extension"; do
    n=$((n + 1)); open "x-apple.systempreferences:$pane"; sleep 6; screencapture -x "$results/settings $n.png"
done
osascript -e 'quit app "System Settings"'

say "Simulators"
xcrun simctl list devices available | head -12
id="$(xcrun simctl create Test "iPhone 17" 2> /dev/null || xcrun simctl create Test "iPhone 16" 2>&1)"; echo "made $id"
data="$HOME/Library/Developer/CoreSimulator/Devices/$id"
limit 240 xcrun simctl boot "$id"; limit 240 xcrun simctl bootstatus "$id" 2>&1 | tail -1; du -sh "$data/data"; xcrun simctl shutdown "$id"; sleep 3
mv "$data/data" "$HOME/moved data"; ls "$data"
limit 240 xcrun simctl boot "$id"; echo "booting without data: $?"; limit 240 xcrun simctl bootstatus "$id" 2>&1 | tail -1; ls "$data"; du -sh "$data/data"
xcrun simctl shutdown "$id"; sleep 3
mv "$data" "$HOME/moved device"; xcrun simctl list devices | grep -i "test\|unavailable" | head -3
