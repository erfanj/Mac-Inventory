#!/bin/bash
# Lets the app use itself in several ways. It's only right if it always answers, and if it shows what's really there.
# Usage: self-test.sh <app> <folder for the results> [tests]
#
# Without any names, this runs all tests: lists crowd trash windows quit access monkey disk pictures. If a test only fails
# sometimes, name it as many times as it should run.
#
# Only debug versions of the app can do this. It should have another bundle identifier than the real one. Otherwise, it
# also changes its settings.
set -uo pipefail

app="$(cd "$1" && pwd)"
mkdir -p "$2/pictures"
results="$(cd "$2" && pwd)"
shift 2
[ $# -gt 0 ] || set -- lists crowd trash windows quit access monkey disk pictures
demo="/Users/Shared/Mac Inventory Demo"
start="$(mktemp)"
failures=0
# What the app is opened with.
places=()

# Usage: try <name> <test> [arguments]
try() {
    local name="$1" number=1
    while [ -e "$results/$name.txt" ]; do
        number=$((number + 1))
        name="$1 $number"
    done
    local output="$results/$name.txt"
    echo "== $name"
    shift
    # Opened like this, its window is the active one. If even its own watchdog doesn't notice that it hangs, this ends it.
    perl -e 'alarm shift; exec @ARGV' 900 \
        open -n -W -a "$app" ${places[@]+"${places[@]}"} \
        --args --self-test "$@" --seconds 40 --output "$output"
    pkill -f "$app/Contents/MacOS/"
    grep -E '^(passed|failed|seed|round|  [^ ])' "$output" | tail -60
    if ! grep -q '^passed$' "$output"; then
        echo "It didn't pass."
        failures=$((failures + 1))
    fi
}

# Takes the pictures that the app asks for, because macOS doesn't let the app record the screen.
take_pictures() {
    local window name
    while sleep 0.2; do
        sed -n 's/^picture //p' "$results/pictures.txt" 2> /dev/null | while read -r window name; do
            [ -f "$results/pictures/$name.png" ] || screencapture -x -o -l"$window" "$results/pictures/$name.png"
        done
    done
}

# The list of apps with Full Disk Access, which System Settings shows.
access="/Library/Application Support/com.apple.TCC/TCC.db"
identifier="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Contents/Info.plist")"
ours="service = 'kTCCServiceSystemPolicyAllFiles' and client = '$identifier'"

# Puts a switch on the list that's on, but for another version of the app. That's what an update leaves behind.
put_old_switch() {
    local requirement
    requirement="$(mktemp)"
    csreq -r '=cdhash H"0123456789012345678901234567890123456789"' -b "$requirement"
    sudo sqlite3 "$access" "delete from access where $ours;
        insert into access (service, client, client_type, auth_value, auth_reason, auth_version, csreq,
            indirect_object_identifier, flags)
        values ('kTCCServiceSystemPolicyAllFiles', '$identifier', 0, 2, 4, 1, X'$(xxd -p "$requirement" | tr -d '\n')',
            'UNUSED', 0);"
    sudo killall tccd
    sleep 2
}

# Usage: expect_switches <how many>
expect_switches() {
    local number
    number="$(sudo sqlite3 "$access" "select count(*) from access where $ours and auth_value = 2")"
    [ "$number" = "$1" ] && return
    echo "There are $number switches that are on, and not $1."
    failures=$((failures + 1))
}

# Starts the app while macOS keeps it from some files, with the same error as without the permission, and looks at what the
# app says. It also scans the folder "Protected" among the results. Usage: expect_access <text> [paths]
expect_access() {
    local text="$1" profile="(version 1) (allow default)" path
    shift
    for path in "$@"; do profile="$profile (deny file-read-data (subpath \"$path\"))"; done
    perl -e 'alarm shift; exec @ARGV' 60 \
        sandbox-exec -p "$profile" "$app/Contents/MacOS/Mac Inventory" --self-test access \
        --protected "$results/Protected" > "$results/access.txt" 2>&1
    grep -q "^  $text\.$" "$results/access.txt" && return
    echo "It should say \"$text\". It couldn't read: $*"
    cat "$results/access.txt"
    failures=$((failures + 1))
}

for test in "$@"; do
    case "$test" in
    lists)
        try "lists with scroll bars" lists -AppleShowScrollBars Always
        try "lists without scroll bars" lists -AppleShowScrollBars WhenScrolling
        ;;
    crowd) try "very many files" crowd ;;
    trash) try "the Trash" trash ;;
    windows)
        try "several folders" windows
        places=("$results/"{One,Two,Three})
        mkdir -p "${places[@]}"
        try "several folders at the start" windows --opened "One,Two,Three"
        rmdir "${places[@]}"
        places=()
        try "several folders in tabs" windows -AppleWindowTabbingMode always
        # Like this, macOS keeps windows when an app quits, as it does when the Mac restarts.
        try "leaving the window" leave -NSQuitAlwaysKeepsWindows YES
        try "finding the window again" return -NSQuitAlwaysKeepsWindows YES
        ;;
    quit)
        try "quitting" quit
        try "quitting before a restart" quit --for restart
        try "quitting for the second time" quit --impatient YES
        try "quitting after a restart that didn't work" quit --impatient YES --for restart
        ;;
    access)
        # macOS protects this list, except on Macs without System Integrity Protection, such as those of GitHub.
        if ! csrutil status | grep -q "status: disabled"; then
            echo "This Mac can't test Full Disk Access."
            continue
        fi
        echo "== Full Disk Access"
        mkdir -p ~/.Trash ~/Library/Safari "$results/Protected"
        expect_access "Full Disk Access is on"
        expect_access "Full Disk Access is off" "$access" ~/.Trash ~/Library/Safari ~/Library/Mail
        # People can allow only some folders since macOS 27.3.
        expect_access "Full Disk Access is off" "$access" ~/.Trash
        # Some day, macOS may keep that file to itself, even if people have allowed everything.
        expect_access "Full Disk Access is on" "$access"

        # It's the same error for the backups of Time Machine, for other disks if people have said no when macOS asked them,
        # and for some folders of Apple's that no other app can ever read.
        expect_access "The folder can be read"
        expect_access "Full Disk Access would help" "$access" ~/.Trash "$results/Protected"
        expect_access "Full Disk Access wouldn't help" "$results/Protected"

        # When people start the app for the first time, it has no settings yet.
        defaults delete "$identifier"
        expect_access "This is the first version"
        expect_access "This is the first version"
        touch "$app/Contents/MacOS/Mac Inventory"
        expect_access "This is an update"
        rmdir "$results/Protected"

        put_old_switch
        # As long as the app doesn't know which build the switch is for, it takes it for that of an earlier version.
        try "an old switch" access --open-settings YES -pretendsToLackAccess YES -fullDiskAccessBuild unknown
        expect_switches 0
        # If someone has just turned it on, it only counts after a new start. So it has to stay.
        put_old_switch
        try "a new switch" access --open-settings YES -pretendsToLackAccess YES
        expect_switches 1
        sleep 5
        screencapture -x "$results/pictures/full disk access.png"
        killall "System Settings"
        sudo sqlite3 "$access" "delete from access where $ours"
        ;;
    monkey)
        try "random use" monkey
        try "random use with scroll bars" monkey -AppleShowScrollBars Always
        ;;
    disk) try "a whole disk" disk ;;
    pictures)
        [ -d "$demo" ] || continue
        # Most people have a Retina display, and GitHub's Macs don't.
        tool="$(mktemp -d)/retina-display"
        clang -fobjc-arc -framework Cocoa -o "$tool" "$(dirname "$0")/retina-display.m"
        "$tool" &
        display=$!
        sleep 4
        take_pictures &
        camera=$!
        try "pictures" pictures --demo "$demo" --pictures "$results/pictures"
        kill $camera $display 2> /dev/null
        ;;
    *)
        echo "There's no test called \"$test\"."
        failures=$((failures + 1))
        ;;
    esac
done

# What macOS writes down when an app crashes. That takes it a moment.
sleep 5
find ~/Library/Logs/DiagnosticReports -name "Mac Inventory*.ips" -newer "$start" -exec cp {} "$results" \; 2> /dev/null
if ls "$results"/*.ips > /dev/null 2>&1; then
    echo "It crashed."
    failures=$((failures + 1))
fi
[ $failures -eq 0 ]
