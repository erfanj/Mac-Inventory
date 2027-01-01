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
    sudo killall tccd; sleep 2
}

sw_vers; csrutil status
sudo spctl --global-enable || true; spctl --status
python3 -m http.server 8123 --bind 127.0.0.1 2> /tmp/server.log & server=$!
trap 'kill $server' EXIT
sleep 2

for name in certificate adhoc switched off tampered; do
    echo; echo "== $name"
    id="io.github.erfanj.MacInventoryUpdates.$name"
    app="/Applications/Updates $name.app"
    ditto "$name/1/Updates $name.app" "$app"
    [ $name = off ] && defaults write "$id" SUEnableAutomaticChecks -bool false
    case $name in adhoc | switched) after=1 ;; *) after=0 ;; esac
    case $name in off | tampered) newest=1 ;; *) newest=2 ;; esac

    answer=$(start)
    check "before it's allowed, access is not 0" yes "$([ "${answer#* }" != 0 ] && echo yes || echo "no ($answer)")"
    allow
    quit
    # Starting again could already install the update, so the version is only looked at after that.
    if [ "$(version "$app")" = 1 ]; then
        check "version 1 with Full Disk Access" "1 0" "$(start)"
        for _ in $(seq 40); do grep -q "GET /$name/update.dmg" /tmp/server.log && break; sleep 1; done
        sleep 12
        [ $name = certificate ] && screencapture -x /tmp/update-test.png
        quit
    fi
    for _ in $(seq 30); do [ "$(version "$app")" = 2 ] && break; sleep 1; done
    check "version after quitting" $newest "$(version "$app")"
    check "looked for updates" "$([ $name = off ] && echo no || echo yes)" \
        "$(grep -q "GET /$name/appcast.xml" /tmp/server.log && echo yes || echo no)"
    check "intact" yes "$(codesign --verify --deep --strict "$app" && echo yes || echo no)"
    check "marked as downloaded" no "$(xattr -p com.apple.quarantine "$app" > /dev/null 2>&1 && echo yes || echo no)"
    answer=$(start)
    if [ $after = 0 ]; then
        check "access afterwards" "$newest 0" "$answer"
    else
        check "permission gets lost" yes "$([ "${answer#* }" != 0 ] && echo yes || echo "no ($answer)")"
    fi
    quit
done

echo; echo "== The same version, downloaded with a browser"
id=io.github.erfanj.MacInventoryUpdates.certificate
ditto "/Applications/Updates certificate.app" "/Applications/Downloaded.app"
app=/Applications/Downloaded.app
xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;" "$app"
spctl --assess --type execute -vv "$app"
echo "start: $(start)"
screencapture -x /tmp/update-test-gatekeeper.png

echo; cat /tmp/server.log
log show --last 15m --style compact --predicate 'process == "Autoupdate" OR (subsystem == "org.sparkle-project.Sparkle") OR (process == "tccd" AND eventMessage CONTAINS "MacInventoryUpdates" AND eventMessage CONTAINS[c] "req")' > /tmp/update-test.log || true
exit $failed
