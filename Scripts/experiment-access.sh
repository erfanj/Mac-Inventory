#!/bin/bash
# Temporary: what happens to Full Disk Access when a new version of an app replaces an old one. Only for GitHub's Macs.
set -u
id=io.github.erfanj.AccessTest
app="/Applications/Access Test.app"
database="/Library/Application Support/com.apple.TCC/TCC.db"
results="$PWD/build/results"
mkdir -p "$results"
sw_vers; csrutil status

cat > build/app.m <<'E'
#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <fcntl.h>

// Writes down whether macOS lets this app see everything: 0 is allowed, 1 is denied, 2 is not decided.
int main(int argc, const char *argv[]) {
    void *library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW);
    int (*preflight)(CFStringRef, CFDictionaryRef) = dlsym(library, "TCCAccessPreflight");
    void (*request)(CFStringRef, CFDictionaryRef, void (^)(unsigned char)) = dlsym(library, "TCCAccessRequest");
    CFStringRef all = CFSTR("kTCCServiceSystemPolicyAllFiles");
    NSMutableString *text = [NSMutableString stringWithFormat:@"version %d: %d", VERSION, preflight(all, NULL)];
    void (^finish)(void) = ^{
        [text appendString:@"\n"];
        [text writeToFile:@"/tmp/access" atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        exit(0);
    };
    if (argc < 2) finish();
    if (!strcmp(argv[1], "stay")) {
        sleep(9);
        [text appendFormat:@", 9 seconds later %d", preflight(all, NULL)];
        finish();
    }
    int file = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY);
    [text appendFormat:@", opening %s", file < 0 ? strerror(errno) : "works"];
    dispatch_async(dispatch_get_main_queue(), ^{
        request(all, NULL, ^(unsigned char granted) {
            [text appendFormat:@", asking %d, then %d", granted, preflight(all, NULL)];
            finish();
        });
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [text appendString:@", no answer"];
        finish();
    });
    [[NSApplication sharedApplication] run];
}
E
for version in 1 2; do
    bundle="build/$version/Access Test.app/Contents"
    mkdir -p "$bundle/MacOS"
    clang -fobjc-arc -framework AppKit -DVERSION=$version build/app.m -o "$bundle/MacOS/Access Test" || exit 1
    cat > "$bundle/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$id</string>
<key>CFBundleName</key><string>Access Test</string>
<key>CFBundleExecutable</key><string>Access Test</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundleShortVersionString</key><string>$version</string>
</dict></plist>
P
    codesign --force --sign - "build/$version/Access Test.app"
    codesign -d -r- "build/$version/Access Test.app" 2>&1 | grep designated
done

cat > build/pane.swift <<'E'
import AppKit
import ApplicationServices

func get(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func text(_ element: AXUIElement, _ name: String) -> String {
    guard let value = get(element, name) else { return "" }
    return String("\(value)".replacingOccurrences(of: "\n", with: " ").prefix(120))
}
func children(_ element: AXUIElement) -> [AXUIElement] { get(element, "AXChildren") as? [AXUIElement] ?? [] }
func find(_ element: AXUIElement, _ depth: Int = 0, where isWanted: (AXUIElement) -> Bool) -> [AXUIElement] {
    if depth > 30 { return [] }
    return (isWanted(element) ? [element] : []) + children(element).flatMap { find($0, depth + 1, where: isWanted) }
}
func dump(_ element: AXUIElement, _ depth: Int = 0) {
    if depth > 30 { return }
    print(
        String(repeating: " ", count: depth) + text(element, "AXRole"), text(element, "AXSubrole"), text(element, "AXTitle"),
        text(element, "AXDescription"), text(element, "AXValue"), text(element, "AXIdentifier"), separator: "|")
    for child in children(element) { dump(child, depth + 1) }
}

let arguments = CommandLine.arguments
guard let settings = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first else {
    print("System Settings isn't open, trusted \(AXIsProcessTrusted())")
    exit(1)
}
let app = AXUIElementCreateApplication(settings.processIdentifier)
AXUIElementSetMessagingTimeout(app, 5)
let windows = get(app, "AXWindows") as? [AXUIElement] ?? []
if arguments[1] == "dump" {
    print("trusted \(AXIsProcessTrusted()), \(windows.count) windows")
    for window in windows { dump(window) }
    exit(0)
}
/// What's written next to a switch.
func name(_ element: AXUIElement) -> String {
    let own = text(element, "AXTitle") + text(element, "AXDescription")
    guard own.isEmpty, let parent = get(element, "AXParent") else { return own }
    return find(parent as! AXUIElement, where: { text($0, "AXRole") == "AXStaticText" }).map { text($0, "AXValue") }.joined(separator: " ")
}
func frame(_ element: AXUIElement) -> CGRect {
    var point = CGPoint.zero, size = CGSize.zero
    if let value = get(element, "AXPosition") { AXValueGetValue(value as! AXValue, .cgPoint, &point) }
    if let value = get(element, "AXSize") { AXValueGetValue(value as! AXValue, .cgSize, &size) }
    return CGRect(origin: point, size: size)
}
if arguments[1] == "sheet" {
    let fields = windows.flatMap { find($0, where: { text($0, "AXRole") == "AXTextField" }) }
    for field in fields {
        print("field", text(field, "AXSubrole"), text(field, "AXValue"), text(field, "AXDescription"), frame(field))
    }
    let name = fields.first { text($0, "AXSubrole") != "AXSecureTextField" && text($0, "AXSubrole") != "AXSearchField" }
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in all { print(window[kCGWindowOwnerName as String] ?? "", window[kCGWindowBounds as String] ?? "") }
    // Otherwise it's where it was in the pictures, which are as large as the screen.
    let point = name.map { CGPoint(x: frame($0).midX, y: frame($0).midY) } ?? CGPoint(x: 512, y: 400)
    print("click", point)
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.1)
    }
    Thread.sleep(forTimeInterval: 0.5)
    exit(0)
}
let switches = windows.flatMap { find($0, where: { ["AXCheckBox", "AXSwitch"].contains(text($0, "AXRole")) }) }
if arguments[1] == "list" {
    print("  switches: " + switches.map { "\(name($0)) = \(text($0, "AXValue"))" }.joined(separator: ", "))
} else if arguments[1] == "remove" {
    let rows = windows.flatMap { find($0, where: { text($0, "AXRole") == "AXRow" }) }
    let row = rows.last { !find($0, where: { text($0, "AXIdentifier") == arguments[2] + "_Toggle" }).isEmpty }
    let button = windows.flatMap { find($0, where: { text($0, "AXDescription") == "Remove" }) }.first
    guard let row, let button else { print("  There's no such row."); exit(0) }
    let selected = AXUIElementSetAttributeValue(row, "AXSelected" as CFString, kCFBooleanTrue)
    Thread.sleep(forTimeInterval: 1)
    let result = AXUIElementPerformAction(button, "AXPress" as CFString)
    Thread.sleep(forTimeInterval: 2.5)
    print("  selected \(selected.rawValue), removed \(result.rawValue)")
} else if let wanted = switches.first(where: { name($0).contains(arguments[2]) }) {
    let before = text(wanted, "AXValue")
    let result = AXUIElementPerformAction(wanted, "AXPress" as CFString)
    Thread.sleep(forTimeInterval: 2.5)
    print("  pressed \(name(wanted)): \(result.rawValue), \(before) -> \(text(wanted, "AXValue"))")
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    print("  windows: " + Set(all.compactMap { $0[kCGWindowOwnerName as String] as? String }).sorted().joined(separator: ", "))
} else {
    print("  There's no switch for \(arguments[2]).")
}
E
swiftc -swift-version 5 build/pane.swift -o build/pane || exit 1

# The switch wants the password of someone who can administer this Mac.
sudo sysadminctl -addUser helper -password access-test -admin 2>&1 | tail -1
sudo sysadminctl -resetPasswordFor "$USER" -newPassword access-test -adminUser helper -adminPassword access-test 2>&1 | tail -1
for user in helper "$USER"; do dscl . -authonly $user access-test > /dev/null 2>&1 && echo "The password of $user is known."; done

row() {
    sudo sqlite3 "$database" "select 'auth_value ' || auth_value || ', reason ' || auth_reason || ', changed ' || datetime(last_modified, 'unixepoch')
        from access where service = 'kTCCServiceSystemPolicyAllFiles' and client = '$id'" | sed 's/^/  row: /'
    sudo sqlite3 "$database" "select hex(csreq) from access where service = 'kTCCServiceSystemPolicyAllFiles'
        and client = '$id'" | xxd -r -p > /tmp/requirement
    if [ -s /tmp/requirement ]; then echo "  requirement: $(csreq -r /tmp/requirement -t)"; else echo "  no requirement"; fi
}
install() {
    rm -rf "$app"
    ditto "build/$1/Access Test.app" "$app"
    echo "  installed version $1"
}
run() {
    rm -f /tmp/access
    open -W -n "$app" ${1:+--args $1}
    echo "  $(cat /tmp/access)"
}
number=0
picture() {
    number=$((number + 1))
    screencapture -x "$results/$number $1.png"
}
look() {
    osascript -e 'quit app "System Settings"' > /dev/null 2>&1
    sleep 2
    open "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
    sleep 6
    build/pane list
    picture "$1"
}
# Usage: press <name of the picture> [remove]
press() {
    local before
    before="$(row)"
    build/pane "${2:-press}" "Access Test"
    picture "$1"
    [ "$(row)" = "$before" ] || return
    # The name is that of the person who's logged in, and only a click gets there.
    build/pane sheet >> "$results/sheet.txt" 2>&1
    osascript -e 'tell application "System Events"' -e 'key code 124 using command down' -e 'repeat 30 times' \
        -e 'key code 51' -e 'end repeat' -e 'keystroke "helper"' -e 'delay 0.3' -e 'keystroke tab' -e 'delay 0.3' \
        -e 'keystroke "access-test"' -e 'end tell'
    sleep 1
    picture "$1, before the button"
    osascript -e 'tell application "System Events" to key code 36'
    sleep 4
    picture "$1, after the password"
}
# Puts a version on the list. macOS does that when an app tries to read something protected, but not on these Macs.
# Usage: enter <version> <0 for off, 2 for on>
enter() {
    csreq -r="$(codesign -d -r- "build/$1/Access Test.app" 2> /dev/null | sed -n 's/^#* *designated => //p')" -b /tmp/new
    sudo sqlite3 "$database" "INSERT OR REPLACE INTO access
        (service, client, client_type, auth_value, auth_reason, auth_version, csreq, indirect_object_identifier, flags)
        VALUES ('kTCCServiceSystemPolicyAllFiles', '$id', 0, $2, 5, 1, X'$(xxd -p /tmp/new | tr -d '\n')', 'UNUSED', 0)"
    sudo killall tccd
    sleep 2
}
forget() { sudo sqlite3 "$database" "delete from access where client = '$id'"; sudo killall tccd; sleep 2; }

echo; echo "== The first version, switched on"
install 1; enter 1 0; row; look "first version"
build/pane dump > "$results/pane.txt"
press "switched on"; row; run
log show --last 1m --style compact --predicate 'process == "authd" OR process == "SecurityAgent"' > "$results/authd.txt" 2>&1

echo; echo "== The new version"
install 2; run ask; row; look "new version"
echo; echo "== Off and on again"
press "off"; row; press "on again"; row; run; look "off and on again"

echo; echo "== Removed from the list, and on again"
enter 1 2; look "new version again"
press "removed" remove; row
enter 2 0; look "on the list again"; press "on after that"; row; run

echo; echo "== Forgotten with tccutil while the app is running"
enter 1 2; run
rm -f /tmp/access; open -n "$app" --args stay; sleep 2
tccutil reset SystemPolicyAllFiles $id; echo "  tccutil: $?"; row
sleep 9; echo "  $(cat /tmp/access)"
look "forgotten"
enter 2 0; look "on the list after that"; press "on after tccutil"; row; run

log show --last 10m --style compact --predicate 'process == "tccd" AND eventMessage CONTAINS "AccessTest"' > "$results/tccd.txt" 2>&1
exit 0
