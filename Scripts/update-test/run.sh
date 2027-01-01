#!/bin/bash
# Lets each pair of versions update itself and checks what's left of Full Disk Access. Only for GitHub's Macs: it writes
# into the system's list of permissions, which a normal Mac doesn't allow.
set -uo pipefail
cd "$(dirname "$0")/../../build/update-test"
failed=0
check() { # check <what> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "PASS  $1: $3"; else echo "FAIL  $1: expected $2, got $3"; failed=1; fi
}
version() { plutil -extract CFBundleVersion raw "$1/Contents/Info.plist"; }
# Starts the app like Finder does and prints "<version> <access>".
start() {
    rm -f "/tmp/probe-$id"
    open "$app"
    for _ in $(seq 30); do [ -f "/tmp/probe-$id" ] && break; sleep 1; done
    cat "/tmp/probe-$id" 2>/dev/null || echo "didn't start"
}
quit() {
    osascript -e "tell application id \"$id\" to quit" || pkill -TERM -f "$app/Contents/MacOS"
    for _ in $(seq 20); do pgrep -f "$app/Contents/MacOS" > /dev/null || return 0; sleep 1; done
    pkill -KILL -f "$app/Contents/MacOS"
}
# What the switch in System Settings does: it remembers the identifier, and the requirement that the app has to meet.
allow() {
    requirement=$(codesign -d -r- "$app" 2>/dev/null | sed -n 's/^#* *designated => //p')
    echo "      requirement: $requirement"
    csreq -r="$requirement" -b /tmp/requirement || return
    sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access
        (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier, flags)
        VALUES ('kTCCServiceSystemPolicyAllFiles', '$id', 0, 2, 4, 1, X'$(xxd -p /tmp/requirement | tr -d '\n')', 'UNUSED', 0)"
}

sw_vers; csrutil status
sudo spctl --global-enable || true; spctl --status
python3 -m http.server 8123 --bind 127.0.0.1 2> /tmp/server.log & server=$!
trap 'kill $server' EXIT
sleep 2

# One pair of versions, from the first start to the start after the update.
try() {
    name=$1
    id="io.github.erfanj.MacInventoryUpdates.$name"
    app="/Applications/Updates $name.app"
    case $name in adhoc | switched) after=1 ;; *) after=0 ;; esac
    case $name in off | tampered) newest=1 ;; *) newest=2 ;; esac
    echo "== $name"
    check "version 1 with Full Disk Access" "1 0" "$(start)"
    if [ $newest = 2 ]; then
        # Once the update is ready, Sparkle's installer waits for the app to quit.
        for _ in $(seq 60); do pgrep -f "$id.*Autoupdate" > /dev/null && break; sleep 1; done
        sleep 3
    else
        sleep 25
    fi
    [ $name = certificate ] && screencapture -x /tmp/update-test.png
    quit
    if [ $newest = 2 ]; then
        for _ in $(seq 30); do [ "$(version "$app")" = 2 ] && break; sleep 1; done
    else
        sleep 5
    fi
    check "version after quitting" $newest "$(version "$app")"
    check "looked for updates" "$([ $name = off ] && echo no || echo yes)" \
        "$(grep -q "GET /$name/appcast.xml" /tmp/server.log && echo yes || echo no)"
    check "intact" yes "$(codesign --verify --deep --strict "$app" && echo yes || echo no)"
    check "marked as downloaded" no "$(xattr -p com.apple.quarantine "$app" > /dev/null 2>&1 && echo yes || echo no)"
    answer=$(start)
    if [ $after = 0 ]; then
        check "access afterwards" "$newest 0" "$answer"
    else
        check "permission gets lost" "2 yes" "${answer% *} $([ "${answer#* }" != 0 ] && echo yes || echo no)"
    fi
    quit
    return $failed
}

names="certificate adhoc switched off tampered"
# Before anything is allowed. Automatic updates are off meanwhile, so that version 1 stays.
for name in $names; do
    id="io.github.erfanj.MacInventoryUpdates.$name"
    app="/Applications/Updates $name.app"
    ditto "$name/1/Updates $name.app" "$app"
    defaults write "$id" SUEnableAutomaticChecks -bool false
    answer=$(start)
    check "$name: no access before it's allowed" yes \
        "$([[ "$answer" == 1\ [12] ]] && echo yes || echo "no ($answer)")"
    quit
    allow
    [ $name = off ] || defaults delete "$id" SUEnableAutomaticChecks
done
check "updates looked for while that's off" 0 "$(grep -c GET /tmp/server.log)"
sudo killall tccd; sleep 2

# They don't touch each other, so they can all run at once.
tries=()
for name in $names; do try $name > "/tmp/update-test-$name.txt" 2>&1 & tries+=($!); done
for job in "${tries[@]}"; do wait "$job" || failed=1; done
for name in $names; do echo; cat "/tmp/update-test-$name.txt"; done

# The same version as a new download. Opening it waits for an answer to the warning, so that happens in the background.
id=io.github.erfanj.MacInventoryUpdates.certificate
app=/Applications/Downloaded.app
opens() {
    rm -f "/tmp/probe-$id"
    open "$app" & opening=$!
    for _ in $(seq 15); do [ -f "/tmp/probe-$id" ] && break; sleep 1; done
    [ -f "/tmp/probe-$id" ] && echo yes || echo no
    screencapture -x "$1"
    kill $opening 2> /dev/null
}
curl -sSf -o /tmp/download.dmg http://localhost:8123/certificate/update.dmg
hdiutil attach -quiet -nobrowse -mountpoint /tmp/download /tmp/download.dmg
ditto "/tmp/download/Updates certificate.app" "$app"
hdiutil detach -quiet /tmp/download
echo; echo "== Installed with a command in Terminal"
check "opens without Open Anyway" yes "$(opens /tmp/update-test-terminal.png)"
quit
echo; echo "== Downloaded with a browser"
xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;" "$app"
check "opens without Open Anyway" no "$(opens /tmp/update-test-browser.png)"

echo; cat /tmp/server.log
log show --last 15m --style compact --predicate 'process == "Autoupdate" OR (subsystem == "org.sparkle-project.Sparkle") OR (process == "tccd" AND eventMessage CONTAINS "MacInventoryUpdates" AND eventMessage CONTAINS[c] "req")' > /tmp/update-test.log || true
exit $failed
