#!/bin/sh
# Packs "build/Mac Inventory.app" into a disk image for the download, next to a shortcut to the Applications folder.
# Another app and disk image in the "build" folder can be named instead.
set -eu
cd "$(dirname "$0")/.."

app=${1:-build/Mac Inventory.app}
image=${2:-build/Mac-Inventory.dmg}
name=$(basename "$app" .app)
disk="/Volumes/$name"
device=
work=$(mktemp -d)
trap '[ -z "$device" ] || hdiutil detach -quiet -force "$device" || true; rm -rf "$work"' EXIT

# Disk images are sometimes still busy right after something was written to them. This waits for up to a minute.
patiently() {
    for _ in $(seq 20); do
        if "$@"; then return; fi
        sleep 3
    done
    return 1
}

# Remembers the device, such as /dev/disk4. If a disk is busy, it can disappear from /Volumes without being ejected. Then
# trying again only works with its device.
attach() {
    device=$(hdiutil attach "$@" | awk '/^\/dev\/disk/ && !found { print $1; found = 1 }')
    test -n "$device"
}

mkdir "$work/contents"
ditto "$app" "$work/contents/$name.app"
ln -s /Applications "$work/contents/Applications"
patiently hdiutil create -quiet -ov -volname "$name" -srcfolder "$work/contents" -fs APFS -format UDRW "$work/image.dmg"
attach -readwrite -noautoopen "$work/image.dmg"

# Finder remembers in a hidden file on the disk how its window should look.
osascript - "$name" <<'SCRIPT'
on run {diskName}
    tell application "Finder" to tell disk diskName
        open
        set theWindow to container window
        set current view of theWindow to icon view
        set toolbar visible of theWindow to false
        set statusbar visible of theWindow to false
        set bounds of theWindow to {200, 160, 740, 520}
        set theOptions to icon view options of theWindow
        set arrangement of theOptions to not arranged
        set icon size of theOptions to 128
        set text size of theOptions to 13
        set position of item (diskName & ".app") to {150, 160}
        set position of item "Applications" to {390, 160}
        close
        open
        delay 1
        close
    end tell
end run
SCRIPT
patiently test -s "$disk/.DS_Store"
sync
patiently hdiutil detach -quiet "$device"
device=
patiently hdiutil convert -quiet -ov "$work/image.dmg" -format ULMO -o "$image"

# Is everything in there and unchanged?
attach -readonly -nobrowse "$image"
codesign --verify --strict "$disk/$name.app"
diff -r --no-dereference "$app" "$disk/$name.app"
test "$(readlink "$disk/Applications")" = /Applications

(cd "$(dirname "$image")" && shasum -a 256 "$(basename "$image")" > "$(basename "$image").sha256")
echo "Done: $PWD/$image"
