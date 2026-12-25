#!/bin/sh
# Builds "Mac Inventory.app" and puts it into the "build" folder. Needs Xcode 26 or later.
#
#     Scripts/build-app.sh              Build for this Mac.
#     Scripts/build-app.sh --universal  Build for Apple silicon and Intel.
set -eu
cd "$(dirname "$0")/.."

destination="platform=macOS,arch=$(uname -m)"
if [ "${1:-}" = "--universal" ]; then destination="generic/platform=macOS"; fi

xcodebuild build -quiet -project MacInventory.xcodeproj -scheme MacInventory -configuration Release \
    -destination "$destination" -derivedDataPath build/DerivedData
rm -rf "build/Mac Inventory.app"
ditto "build/DerivedData/Build/Products/Release/Mac Inventory.app" "build/Mac Inventory.app"
echo "Done: $PWD/build/Mac Inventory.app"
