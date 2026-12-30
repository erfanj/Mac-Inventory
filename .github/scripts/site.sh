#!/bin/bash
# Temporary. Photographs the website in Safari. With the argument "all", also in WebKit and Chrome at other sizes.
cd "$(dirname "$0")/../.."
out="$PWD/build/site"; mkdir -p "$out"
swiftc -o build/window .github/scripts/window.swift
clang -fobjc-arc -framework Cocoa -o build/retina-display .github/scripts/retina-display.m
build/retina-display & sleep 5
python3 -m http.server 8123 --directory site >/dev/null 2>&1 &
python3 -m http.server 8124 --directory .github/scripts >/dev/null 2>&1 &
# A copy that also draws where nothing gets to the screen.
cp -R site build/drawing && sed -i '' "s/!== 'data:,'/!== null/" build/drawing/renderer.js && grep -c "!== null" build/drawing/renderer.js
python3 -m http.server 8126 --directory build/drawing >/dev/null 2>&1 &
if [ "$1" = all ]; then
    (mkdir -p build/browsers && cd build/browsers && npm init -y >/dev/null && npm install --silent playwright && npx playwright install webkit firefox | tail -1) &
    npm=$!
fi
sudo safaridriver --enable; safaridriver -p 4444 & sleep 2
for look in light dark; do
    osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ $look = dark ] && echo true || echo false)"
    sleep 1
    node .github/scripts/safari.mjs "$look" "$out"
done
if [ "$1" = all ]; then
    wait $npm
    cp .github/scripts/browsers.cjs build/browsers/ && node build/browsers/browsers.cjs "$out"
fi
ls "$out"
