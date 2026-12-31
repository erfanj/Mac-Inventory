#!/bin/bash
# Temporary. Ejects disks many times, and counts how often that needs a second attempt. The argument is "tests", "download" or "plain".
echo "macOS $(sw_vers -productVersion)"
if [ "$1" = tests ]; then
    sed -i '' 's/if attempt > 0 { usleep(250_000) }/if attempt > 0 { print("\\nAGAIN \\(attempt): \\(arguments.joined(separator: " ")): \\(output.split(separator: "\\n").last ?? "")"); usleep(250_000) }/' Core/Tests/InventoryCoreTests/DiskTests.swift
    grep -c AGAIN Core/Tests/InventoryCoreTests/DiskTests.swift
    flags=(--package-path Core -c release -Xswiftc -enable-testing)
    swift build --build-tests "${flags[@]}" 2>&1 | tail -1
    end=$((SECONDS + 560)); n=0; failed=0
    while [ $SECONDS -lt $end ]; do
        n=$((n + 1)); began=$SECONDS
        swift test --skip-build "${flags[@]}" > run.log 2>&1; code=$?; [ $code = 0 ] || failed=$((failed + 1))
        echo "== run $n: exit $code after $((SECONDS - began)) s, $(grep -a "nothingStaysOpen.*passed" run.log | cut -c1-120)"
        grep -aE "^AGAIN|✘|Expectation" run.log | cut -c1-330 | head -30
    done
    echo "== $n runs, $failed failed"
elif [ "$1" = download ]; then
    Scripts/build-app.sh > /dev/null 2>&1; ls build
    sed -i '' 's/        sleep 3/        echo "AGAIN: $*"; sleep 3/' Scripts/make-disk-image.sh; grep -c AGAIN Scripts/make-disk-image.sh
    end=$((SECONDS + 480)); n=0; failed=0
    while [ $SECONDS -lt $end ]; do
        n=$((n + 1)); began=$SECONDS
        Scripts/make-disk-image.sh > run.log 2>&1; code=$?; [ $code = 0 ] || failed=$((failed + 1))
        echo "== image $n: exit $code after $((SECONDS - began)) s, left behind: $(hdiutil info 2> /dev/null | grep -c image-path)"
        grep -v "^Done\|deprecated" run.log | cut -c1-200 | head -20
    done
    echo "== $n images, $failed failed"
else
    for _ in $(seq "$(sysctl -n hw.ncpu)"); do yes > /dev/null & done
    d=$(mktemp -d); mkdir "$d/disk"; n=0; busy=0; failed=0; end=$((SECONDS + 560))
    while [ $SECONDS -lt $end ]; do
        n=$((n + 1))
        hdiutil create -size 100m -fs APFS -volname UNTITLED "$d/$n.dmg" > /dev/null 2>&1 || echo "create failed"
        device=$(hdiutil attach -nobrowse -mountpoint "$d/disk" "$d/$n.dmg" 2> /dev/null | awk '/^\/dev\/disk/ && !found { print $1; found = 1 }')
        mkdir -p "$d/disk/Things/folder"; for f in plain Größe folder/日本語; do head -c 10000 /dev/zero > "$d/disk/Things/$f.txt"; done
        for try in $(seq 0 19); do
            [ "$try" -gt 0 ] && sleep 0.25
            if out=$(hdiutil detach "$device" 2>&1); then break; fi
            [ "$try" = 0 ] && busy=$((busy + 1)); [ "$try" = 19 ] && failed=$((failed + 1))
            echo "AGAIN: disk $n ($device), attempt $try: $(echo "$out" | tail -1)"
        done
        rm -f "$d/$n.dmg"
    done
    echo "== $n disks, $busy busy at first, $failed never ejected, left behind: $(hdiutil info 2> /dev/null | grep -c image-path)"; kill $(jobs -p)
fi
exit 0
