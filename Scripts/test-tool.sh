#!/bin/bash
# Tests the command line tool with files of its own. Build it first:
# swift build --package-path Core -c release --product inventory
set -euo pipefail
cd "$(dirname "$0")/.."
tool="$PWD/Core/.build/release/inventory"
folder="$(mktemp -d)"
trap 'rm -rf "$folder"' EXIT
cd "$folder"

fail() {
    echo "failed: $*" >&2
    exit 1
}
# Checks that something fails, and that it says why.
refuses() {
    local reason="$1" answer
    shift
    if answer="$("$tool" "$@" 2>&1)"; then fail "$* should fail"; fi
    # The bash that macOS has takes the quotation marks for a part of the name without the braces.
    [[ "$answer" == *"$reason"* ]] || fail "$* should say “${reason}”, but says “${answer}”"
}
# The lines that don't depend on time or on how fast it was.
summary() { "$tool" "$@" | grep -vE " ms|scanned on"; }

mkdir -p "stuff/Films, old/Tool.app"
head -c 300000 /dev/zero > "stuff/Films, old/\"one\".mov"
head -c 20000 /dev/zero > "stuff/Films, old/Tool.app/Tool"
head -c 5000 /dev/zero > $'stuff/line\nbreak.txt'
summary stuff > scanned.txt
grep -q "3 files in 3 folders, 0 folders unreadable" scanned.txt || fail "$(cat scanned.txt)"

summary stuff --exclude "stuff/Films, old" > partly.txt
grep -q "1 folder left out" partly.txt || fail "$(cat partly.txt)"
grep -q "1 files in" partly.txt || fail "$(cat partly.txt)"
summary stuff --exclude elsewhere | grep -q "0 folders left out" || fail "nothing should be left out"

mkdir -p home/Library/Caches/{Player,JetBrains} home/.Trash
for file in Library/Caches/Player/a Library/Caches/JetBrains/b .Trash/c; do head -c 2000000 /dev/zero > "home/$file"; done
HOME="$folder/home" "$tool" home --suggest > suggestions.txt
for line in "App Caches" "home/Library/Caches/Player$" "Trash" "home/.Trash$"; do
    grep -q "$line" suggestions.txt || fail "“${line}” is missing in $(cat suggestions.txt)"
done
if grep -q "JetBrains" suggestions.txt; then fail "what doesn't come back shouldn't be suggested"; fi
HOME="$folder/home" "$tool" stuff --suggest | grep -q "nothing that this tool knows of" || fail "nothing should be suggested"

"$tool" stuff --output stuff.inventory > /dev/null
summary stuff.inventory | diff scanned.txt - || fail "the saved scan is different"
"$tool" stuff.inventory -o again.inventory > /dev/null
cmp stuff.inventory again.inventory || fail "saving it again changes it"

head -c 900000 /dev/zero > "stuff/Films, old/new.mov"
rm stuff/line*
"$tool" stuff --compare stuff.inventory --image changes.ppm --size 200x100 > changes.txt
for line in "New: .*stuff/Films, old/new.mov" "Gone: .*stuff/line" "Unchanged (2 files)" "compared with the scan from"; do
    grep -q "$line" changes.txt || fail "“${line}” is missing in $(cat changes.txt)"
done
mkdir elsewhere
refuses "has nothing to do with this one" elsewhere --compare stuff.inventory
rm -r stuff
summary stuff.inventory | diff scanned.txt - || fail "a saved scan shouldn't need the folder"

"$tool" stuff.inventory --output list.CSV > /dev/null
"$tool" stuff.inventory --output list.json > /dev/null
python3 - <<'PYTHON'
import csv, json
rows = list(csv.DictReader(open("list.CSV", encoding="utf-8", newline="")))
root = json.load(open("list.json", encoding="utf-8"))
assert len(rows) == 6, rows
assert rows[2]["Path"].endswith('stuff/Films, old/"one".mov'), rows[2]
assert int(rows[0]["Size of contents (bytes)"]) == 325000, rows[0]
assert any(row["Path"].endswith("line\nbreak.txt") for row in rows), rows
assert root["scannedFolder"].endswith("/stuff") and root["contents"]["files"] == 3, root
assert [item["type"] for item in root["contents"]["contents"]] == ["folder", "file"], root
PYTHON

"$tool" stuff.inventory --image map.ppm --size 200x100 > /dev/null
"$tool" stuff.inventory --image ages.ppm --size 200x100 --color age > /dev/null
for picture in map.ppm ages.ppm changes.ppm; do
    [ "$(head -c 15 $picture | tr '\n' ' ')" = "P6 200 100 255 " ] || fail "$picture isn't a picture"
done
if cmp -s map.ppm ages.ppm; then fail "ages should have other colors than kinds"; fi

head -c 200 stuff.inventory > damaged.inventory
refuses "The file is damaged" damaged.inventory
refuses "No such file or directory" missing
refuses "Not a directory" map.ppm
refuses "--threads needs a number" stuff.inventory --threads many
refuses "--runs needs a number" stuff.inventory --runs 0
refuses "--size needs a width" stuff.inventory --size big
refuses "--color needs" stuff.inventory --color red
refuses "Couldn't open missing" stuff.inventory --compare missing
refuses "--output needs a value" stuff.inventory --output
refuses "Couldn't write" stuff.inventory --output missing/file.csv
refuses "isn't inside" stuff.inventory --image map.ppm --zoom /elsewhere
refuses "usage:" --unknown
echo "The tool works."
