#!/bin/sh
# Signs an app and the parts of Sparkle inside it with the same certificate, from the inside out.
#
#     Scripts/sign-app.sh "build/Mac Inventory.app" <SHA-1 of a certificate in a keychain, or - for none>
#
# macOS remembers permissions such as Full Disk Access for the app's identifier together with its certificate. As long as
# both stay the same, a new version keeps them. Without a certificate, each version counts as a different app.
set -eu
entitlements=$(cd "$(dirname "$0")/.." && pwd)/App/MacInventory.entitlements
app=$1
identity=$2

sign() { codesign --force --sign "$identity" --options runtime --timestamp=none "$@"; }

sparkle="$app/Contents/Frameworks/Sparkle.framework"
sign "$sparkle/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$sparkle/Versions/B/XPCServices/Downloader.xpc"
sign "$sparkle/Versions/B/Autoupdate"
sign "$sparkle/Versions/B/Updater.app"
sign "$sparkle"
sign --entitlements "$entitlements" "$app"
codesign --verify --deep --strict "$app"
