#!/bin/bash
# Temporary. Lets the app test itself on a server like those in many homes, and looks at what old servers say about sizes.
# Usage: experiment-app.sh [app that tests itself]
sw_vers | tail -2
[ -z "${1:-}" ] || app="$(cd "$1" && pwd)"
cd "$(dirname "$0")/.."
work="$HOME/Experiment"
mkdir -p "$work"/{shared,smb,old} results
shared="$work/shared"

echo "== The server"
brew install -q samba 2>&1 | grep -iE "error|🍺" | tail -1
for name in "smb 1445 0" "old 1446 1048576"; do
    read -r name port roundup <<< "$name"
    mkdir -p "$work/samba/$name"
    cat > "$work/$name.conf" <<C
[global]
server role = standalone server
map to guest = Bad User
guest account = $USER
smb ports = $port
bind interfaces only = yes
interfaces = lo0
private dir = $work/samba/$name
state directory = $work/samba/$name
cache directory = $work/samba/$name
lock directory = $work/samba/$name
pid directory = $work/samba/$name
ncalrpc dir = $work/samba/$name/ncalrpc
log file = $work/samba/$name/log
log level = 3
load printers = no
allocation roundup size = $roundup
vfs objects = fruit streams_xattr
fruit:metadata = stream
[shared]
path = $shared
read only = no
guest ok = yes
force user = $USER
C
done
start() {
    local name="$1" port="$2"
    shift 2
    "$@" "$(brew --prefix)/sbin/samba-dot-org-smbd" -D -s "$work/$name.conf"
    sleep 3
    mount_smbfs -N "//guest:@127.0.0.1:$port/shared" "$work/$name" || sudo tail -20 "$work/samba/$name/log"
}
start smb 1445 sudo
start old 1446 sudo
mount | grep Experiment
for name in smb old; do
    if mkdir "$work/$name/try $name"; then echo "can write to $name"; rmdir "$work/$name/try $name"
    else
        sudo grep -iE "denied|fail|error|mkdir|create" "$work/samba/$name/log" | tail -30
        echo "-- without the modules"
        diskutil quiet unmount "$work/$name"
        sudo pkill -f samba-dot-org-smbd
        sleep 2
        sed -i '' -e '/vfs objects/d' -e '/fruit/d' "$work/$name.conf"
        start "$name" "$([ $name = smb ] && echo 1445 || echo 1446)" sudo
        mkdir "$work/$name/try $name" && echo "can write to $name without them" && rmdir "$work/$name/try $name"
    fi
done

echo "== Sizes"
mkdir "$shared/sizes"
for bytes in 1 5000 300000 1048576 1048577 3000000; do head -c $bytes /dev/urandom > "$shared/sizes/$bytes"; done
touch "$shared/sizes/0"
python3 -I -c "
import os, sys
with open(sys.argv[1] + '/sparse', 'wb') as f: f.truncate(50_000_000); f.seek(10_000_000); f.write(b'x' * 2_000_000)" "$shared/sizes"
for place in shared smb old; do echo "-- $place"; (cd "$work/$place/sizes" && stat -f "%N: %z bytes, %b blocks, number %i, %Sm" *); done
[ -n "${app:-}" ] || exit 0

echo "== The app"
try() {
    local name="$1" output="$PWD/results/$1.txt"
    shift
    echo "-- $name"
    perl -e 'alarm shift; exec @ARGV' 600 \
        open -n -W -a "$app" --args --self-test "$@" --folder "$work/smb" --seconds 60 --output "$output"
    pkill -f "$app/Contents/MacOS/"
    grep -E '^(passed|failed|seed|round|  [^ ])' "$output" | tail -40
}
try "lists" lists
try "random use" monkey
try "more random use" monkey
try "several folders" windows
# At the end, it wants to use the Trash, and there is none.
try "very many files" crowd --files 10000
mount | grep Experiment
ls ~/Library/Logs/DiagnosticReports | grep -i inventory
