#!/bin/bash
# Temporary. Scans the same files on this Mac, on servers, and on unusual disks, and compares what comes out.
# Usage: experiment-shares.sh [tests]
sw_vers | tail -2
cd "$(dirname "$0")/.."
work="$HOME/Experiment"
mkdir -p "$work"/{shared,samba,smb,nfs,case,udf,iso}
shared="$work/shared"

echo "== Files"
ditto /usr/share/zoneinfo "$shared/zoneinfo" 2> /dev/null
ditto /System/Library/CoreServices/Dock.app "$shared/Dock.app" 2> /dev/null
ditto /System/Library/Sounds "$shared/Sounds" 2> /dev/null
python3 -I - "$shared" <<'P'
import os, sys, unicodedata
root = os.path.join(sys.argv[1], "odd"); os.makedirs(root)
def make(name, size=3000):
    try:
        with open(os.path.join(root, name), "wb") as f: f.write(b"x" * size)
    except OSError as e: print("can't make", repr(name), e)
for name in ["a:b", "back\\slash", "quote\"s", "ask?", "star*", "pipe|", "less<", "more>", "trailing space ", "trailing dot.",
             " leading", "line\nbreak", "tab\there", "emoji 🗂️", "日本語", "CON", "aux.txt", "x" * 255, ".hidden", "._double", "Icon\r",
             unicodedata.normalize("NFC", "nfc ünï"), unicodedata.normalize("NFD", "nfd ünï"), "percent %20", "#hash", "~tilde"]:
    make(name)
make("empty", 0); make("one byte", 1); make("large", 30_000_000)
with open(os.path.join(root, "sparse"), "wb") as f: f.truncate(500_000_000); f.seek(100_000_000); f.write(b"x" * 1_000_000)
os.link(os.path.join(root, "large"), os.path.join(root, "large again"))
os.symlink("large", os.path.join(root, "link")); os.symlink("/usr", os.path.join(root, "link to folder")); os.symlink("nowhere", os.path.join(root, "broken link"))
os.makedirs(os.path.join(root, "deep/" + "/".join("level %d" % i for i in range(60)))); make("deep/" + "/".join("level %d" % i for i in range(60)) + "/end")
os.makedirs(os.path.join(root, "locked")); make("locked/secret"); os.chmod(os.path.join(root, "locked"), 0)
os.makedirs(os.path.join(root, "many"))
for i in range(20000): open(os.path.join(root, "many", "file %d.txt" % i), "wb").write(b"x" * (i % 9000))
P
ditto --hfsCompression /usr/share/dict "$shared/compressed" 2> /dev/null
find "$shared" | wc -l

echo "== A server like those in many homes"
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
sleep 3
mount_smbfs -N "//guest:@127.0.0.1:1445/shared" "$work/smb" || tail -20 "$work/samba/log"

echo "== NFS"
echo "$shared -alldirs -mapall=$USER localhost" | sudo tee /etc/exports
sudo nfsd enable 2>&1 | tail -1
sudo nfsd start 2>&1 | tail -1
sleep 3
showmount -e localhost
sudo mount -t nfs -o resvport,vers=3 "localhost:$shared" "$work/nfs"

echo "== Disks"
hdiutil create -quiet -size 900m -fs "Case-sensitive APFS" -volname Case "$work/case.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$work/case" "$work/case.dmg"
cp -Rpc "$shared/" "$work/case" 2>&1 | head -5
chmod 755 "$shared/odd/locked"
mkdir "$work/small"
ditto "$shared/zoneinfo" "$work/small/zoneinfo"
ditto "$shared/Dock.app" "$work/small/Dock.app"
ditto "$shared/Sounds" "$work/small/Sounds"
chmod 0 "$shared/odd/locked"
hdiutil makehybrid -quiet -udf -udf-volume-name Disc -o "$work/udf.iso" "$work/small"
hdiutil attach -quiet -nobrowse -mountpoint "$work/udf" "$work/udf.iso"
hdiutil makehybrid -quiet -iso -joliet -iso-volume-name Disc -joliet-volume-name Disc -o "$work/iso.iso" "$work/small"
hdiutil attach -quiet -nobrowse -mountpoint "$work/iso" "$work/iso.iso"
mount | grep Experiment

cat > "$work/compare.py" <<'P'
import csv, sys, unicodedata
def load(path):
    with open(path, newline="", encoding="utf-8") as f: rows = list(csv.DictReader(f))
    root = rows[0]["Path"]
    return {unicodedata.normalize("NFC", r["Path"][len(root):]): r for r in rows}
a, b = load(sys.argv[1]), load(sys.argv[2])
only = [sorted(set(a) - set(b)), sorted(set(b) - set(a))]
print("  %d and %d items, %d only here, %d only there" % (len(a), len(b), len(only[0]), len(only[1])))
for what, paths in zip(["only here", "only there"], only):
    for p in paths[:12]: print("    %s: %r" % (what, p[:90]))
for column in list(a[""])[1:]:
    different = [p for p in a if p in b and a[p][column] != b[p][column]]
    files = [p for p in different if a[p]["Type"] not in ("Folder", "Package")]
    print("  %s: %d differ, %d of them aren't folders" % (column, len(different), len(files)))
    for p in (files or different)[:6]: print("    %r: %s, %s" % (p[-60:], a[p][column], b[p][column]))
P

echo "== Scans"
swift build -c release --package-path Core --product inventory 2>&1 | tail -1
tool="$PWD/Core/.build/release/inventory"
"$tool" "$shared" --runs 3 --output "$work/here.csv" | sed -n 2,4p
"$tool" "$work/small" --output "$work/small.csv" > /dev/null
for place in smb nfs case; do
    echo "-- $place"
    perl -e 'alarm shift; exec @ARGV' 300 "$tool" "$work/$place" --runs 3 --output "$work/$place.csv" | sed -n 2,4p
    python3 -I "$work/compare.py" "$work/here.csv" "$work/$place.csv"
done
for place in udf iso; do
    echo "-- $place"
    perl -e 'alarm shift; exec @ARGV' 300 "$tool" "$work/$place" --output "$work/$place.csv" | sed -n 2,4p
    python3 -I "$work/compare.py" "$work/small.csv" "$work/$place.csv"
done

[ "${1:-}" = tests ] || exit 0
echo "== Tests"
sed -i '' 's|place: URL = FileManager.default.temporaryDirectory|place: URL = ProcessInfo.processInfo.environment["TEST_PLACE"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory|' \
    Core/Tests/InventoryCoreTests/TemporaryFolder.swift
git diff --stat
swift build --package-path Core --build-tests 2>&1 | tail -1
for place in case smb nfs; do
    echo "-- $place"
    TEST_PLACE="$work/$place" perl -e 'alarm shift; exec @ARGV' 420 \
        swift test --package-path Core --skip-build > "$work/$place.log" 2>&1
    grep -aE "✘|Test run with|Caught error" "$work/$place.log" | grep -vE "^✘ (Suite|Test case)" | cut -c1-330 | head -90
done
