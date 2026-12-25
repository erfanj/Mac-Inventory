#!/bin/sh
# Builds "Mac Inventory.app" and puts it into the "build" folder. Needs Xcode 27 and a Mac with Apple silicon.
set -eu
cd "$(dirname "$0")/.."

xcodebuild build -quiet -project MacInventory.xcodeproj -scheme MacInventory -configuration Release \
    -destination platform=macOS,arch=arm64 -derivedDataPath build/DerivedData ONLY_ACTIVE_ARCH=YES
rm -rf "build/Mac Inventory.app"
ditto "build/DerivedData/Build/Products/Release/Mac Inventory.app" "build/Mac Inventory.app"
echo "Done: $PWD/build/Mac Inventory.app"
