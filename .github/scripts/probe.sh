#!/bin/bash
# Temporary. Runs the small test app with different simulated protections of the Trash.
cd "$(dirname "$0")"; out="$PWD/../../build/probe"; mkdir -p "$out"; sw_vers -productVersion
app="$HOME/Probe.app"; mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.erfanj.probe</string>
<key>CFBundleName</key><string>Probe</string>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSAppleEventsUsageDescription</key><string>To undo a move to the Trash, Probe asks Finder to put things back.</string>
</dict></plist>
P
cat > "$out/entitlements.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>com.apple.security.automation.apple-events</key><true/></dict></plist>
P
swiftc -swift-version 5 -o "$app/Contents/MacOS/Probe" probe.swift & swiftc -swift-version 5 -o "$out/disclaim" disclaim.swift & wait
codesign --force --options runtime --entitlements "$out/entitlements.plist" --sign - "$app"

# Waits for a question from macOS, prints it, and answers it.
answer() {
    perl -e 'alarm 25; exec @ARGV' osascript - "$1" <<'S'
on run {wanted}
    tell application "System Events"
        repeat 40 times
            repeat with theProcess in (every process whose name is "UserNotificationCenter" or name is "CoreServicesUIAgent" or name is "tccd")
                if exists window 1 of theProcess then
                    set theTexts to value of static texts of window 1 of theProcess
                    set theButtons to name of buttons of window 1 of theProcess
                    do shell script "screencapture -x ~/question.png"
                    repeat with theButton in buttons of window 1 of theProcess
                        if (wanted is "yes" and name of theButton is in {"Allow", "OK"}) or (wanted is "no" and name of theButton contains "Don") then
                            click theButton
                            exit repeat
                        end if
                    end repeat
                    return {"question:", theTexts, theButtons}
                end if
            end repeat
            delay 0.25
        end repeat
    end tell
    return "no question"
end run
S
}
try() { # <what to deny> [answer] [where]
    echo; echo "== Denied: $1"
    profile="(version 1)(allow default)(deny $1 ${3:-(subpath \"$HOME/.Trash\")})"; echo "$profile"
    "$out/disclaim" /usr/bin/sandbox-exec -p "$profile" "$app/Contents/MacOS/Probe" > "$out/log.txt" 2>&1 & pid=$!
    if [ -n "$2" ]; then answer "$2"; fi
    for _ in $(seq 60); do kill -0 $pid 2> /dev/null || break; sleep 0.25; done
    if kill $pid 2> /dev/null; then echo "(had to be stopped)"; screencapture -x "$out/stuck-$RANDOM.png"; fi
    cat "$out/log.txt"; ls "$HOME/Probe things"; rm -rf "$HOME/Probe things"
}
mkdir -p ~/.Trash; echo "something else" > ~/.Trash/Twice.txt
inside="(regex #\"^$HOME/\\.Trash/.+\")"
try "file-read-data file-write-unlink" yes
try "file-read-data file-write-unlink"
try "file-read* file-write-unlink" "" "$inside"
try "file-read* file-write*" "" "$inside"
tccutil reset AppleEvents io.github.erfanj.probe
try "file-read-data file-write-unlink" no
echo; echo "Finder knows where things in the Trash were before: $(grep -a -o 'ptb[LN]' ~/.Trash/.DS_Store | sort | uniq -c | tr '\n' ' ')"
cp ~/question.png "$out/" 2> /dev/null; true
