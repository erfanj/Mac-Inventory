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

"$tool" stuff --output stuff.inventory > /dev/null
summary stuff.inventory | diff scanned.txt - || fail "the saved scan is different"
"$tool" stuff.inventory -o again.inventory > /dev/null
cmp stuff.inventory again.inventory || fail "saving it again changes it"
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
[ "$(head -c 15 map.ppm | tr '\n' ' ')" = "P6 200 100 255 " ] || fail "that isn't a picture"

head -c 200 stuff.inventory > damaged.inventory
refuses "The file is damaged" damaged.inventory
refuses "No such file or directory" missing
refuses "Not a directory" map.ppm
refuses "--threads needs a number" stuff.inventory --threads many
refuses "--runs needs a number" stuff.inventory --runs 0
refuses "--size needs a width" stuff.inventory --size big
refuses "--output needs a value" stuff.inventory --output
refuses "Couldn't write" stuff.inventory --output missing/file.csv
refuses "isn't inside" stuff.inventory --image map.ppm --zoom /elsewhere
refuses "usage:" --unknown
echo "The tool works."
