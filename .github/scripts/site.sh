#!/bin/bash
# Temporary. Photographs the website in Safari, and in WebKit and Chrome at other sizes.
cd "$(dirname "$0")/../.."
out="$PWD/build/site"; mkdir -p "$out"
clang -fobjc-arc -framework Cocoa -o build/retina-display .github/scripts/retina-display.m
build/retina-display & sleep 5
python3 -m http.server 8123 --directory site >/dev/null 2>&1 &
mkdir -p build/browsers && (cd build/browsers && npm init -y >/dev/null && npm install --silent playwright && npx playwright install webkit | tail -1) &
npm=$!
sudo safaridriver --enable; safaridriver -p 4444 & sleep 2
for look in light dark; do
    osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ $look = dark ] && echo true || echo false)"
    sleep 1
    node .github/scripts/safari.mjs "$look" "$out"
done
wait $npm
cp .github/scripts/browsers.cjs build/browsers/ && node build/browsers/browsers.cjs "$out"
kill %1 %2 %4
ls "$out"
