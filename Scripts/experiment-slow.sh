#!/bin/bash
# Temporary. Measures how long a scan of a server takes if each answer needs a while, as it does over Wi-Fi.
sw_vers | tail -2
cd "$(dirname "$0")/.."
work="$HOME/Experiment"
mkdir -p "$work"/{shared,samba,smb,nfs}
shared="$work/shared"
python3 -I - "$shared" <<'P'
import os, sys
for a in range(20):
    for b in range(20):
        folder = "%s/folder %d/inside %d" % (sys.argv[1], a, b); os.makedirs(folder)
        for c in range(50): open("%s/file %d.txt" % (folder, c), "wb").write(b"x" * (c * 100))
P
brew install -q samba 2>&1 | grep -iE "error|🍺" | tail -3
cat > "$work/smb.conf" <<C
[global]
server role = standalone server
map to guest = Bad User
guest account = $USER
smb ports = 1445
bind interfaces only = yes
interfaces = lo0
private dir = $work/samba
state directory = $work/samba
cache directory = $work/samba
lock directory = $work/samba
pid directory = $work/samba
ncalrpc dir = $work/samba/ncalrpc
log file = $work/samba/log
load printers = no
vfs objects = fruit streams_xattr
fruit:metadata = stream
[shared]
path = $shared
read only = no
guest ok = yes
force user = $USER
C
"$(brew --prefix)/sbin/samba-dot-org-smbd" -D -s "$work/smb.conf"
echo "$shared -alldirs -mapall=$USER localhost" | sudo tee /etc/exports > /dev/null
sudo nfsd enable > /dev/null 2>&1
sudo nfsd start > /dev/null 2>&1
sleep 3

perl -pi -e 's/if !alwaysReadsPortably, volume\.isLocal \{/if getenv("BULK") != nil || volume.isLocal {/' \
    Core/Sources/InventoryCore/Scanning/DiskScanner.swift
git diff --stat
swift build -c release --package-path Core --product inventory 2>&1 | grep -E "error|Compiling|Build" | tail -2
tool="$PWD/Core/.build/release/inventory"

mount_it() {
    if [ "$1" = smb ]; then mount_smbfs -N "//guest:@127.0.0.1:1445/shared" "$work/smb"
    else sudo mount -t nfs -o resvport,vers=3 "localhost:$shared" "$work/nfs"; fi
}
# Each scan starts without anything that macOS has remembered from the one before.
measure() {
    local place="$1" threads="$2"
    mount_it "$place" || return
    perl -e 'alarm shift; exec @ARGV' 120 "$tool" "$work/$place" ${threads:+--threads $threads} | sed -n 3,4p | tr '\n' ' '
    echo " [$place, ${threads:-automatic} threads${BULK:+, many at once}]"
    diskutil quiet unmount "$work/$place" || sudo umount -f "$work/$place"
}
for delay in 0 1 5; do
    echo "== $delay ms more in each direction"
    sudo dnctl -q flush
    if [ $delay != 0 ]; then
        sudo dnctl pipe 1 config delay ${delay}ms
        printf 'dummynet out quick proto tcp from any to any port {1445, 2049} pipe 1\ndummynet out quick proto tcp from any port {1445, 2049} to any pipe 1\n' | sudo pfctl -q -f - 2>&1 | grep -v ALTQ
        sudo pfctl -q -E 2> /dev/null
    fi
    for threads in 1 "" 8 16 24 48; do measure smb "$threads"; done
    for threads in 1 "" 24; do BULK=1 measure smb "$threads"; done
    for threads in "" 24; do measure nfs "$threads"; done
    for threads in "" 24; do BULK=1 measure nfs "$threads"; done
done
