#!/bin/bash
# Temporary. Looks for whoever keeps small test disks busy. The argument is "tests" or "plain", for the same without the app's code.
sw_vers -productVersion; end=$((SECONDS + 560))
if [ "$1" = tests ]; then
    flags=(--package-path Core -c release -Xswiftc -enable-testing)
    swift build --build-tests "${flags[@]}" 2>&1 | tail -1
    end=$((SECONDS + 560)); n=0
    while [ $SECONDS -lt $end ]; do
        n=$((n + 1)); began=$SECONDS
        swift test --skip-build "${flags[@]}" > run.log 2>&1; code=$?
        echo "== run $n: exit $code after $((SECONDS - began)) s"
        grep -aE "^BUSY|^WHO|^[A-Za-z_.]+ +[0-9]+ +[a-z_]+ |✘|Expectation" run.log | cut -c1-330 | head -60
    done
else
    for _ in $(seq "$(sysctl -n hw.ncpu)"); do yes > /dev/null & done
    d=$(mktemp -d); mkdir "$d/disk"; n=0; busy=0
    while [ $SECONDS -lt $end ]; do
        n=$((n + 1)); fs=APFS; [ $((n % 4)) = 0 ] && fs=HFS+
        hdiutil create -size 100m -fs $fs -volname UNTITLED "$d/$n.dmg" > /dev/null || echo "create failed"
        hdiutil attach -nobrowse -mountpoint "$d/disk" "$d/$n.dmg" > /dev/null || echo "attach failed"
        mkdir -p "$d/disk/Things/folder"; for f in plain Größe folder/日本語; do head -c 10000 /dev/zero > "$d/disk/Things/$f.txt"; done
        for try in $(seq 0 19); do
            [ "$try" -gt 0 ] && sleep 0.25
            if out=$(hdiutil detach "$d/disk" 2>&1); then break; fi
            [ "$try" = 0 ] && { busy=$((busy + 1)); began=$SECONDS; }
            echo "BUSY disk $n ($fs) attempt $try: $out"; sudo lsof -w -n -P "$d/disk" | cut -c1-200
        done
        [ "$try" -gt 0 ] && echo "== disk $n was busy for $((SECONDS - began)) s, gave up: $([ "$try" = 19 ] && echo yes || echo no)"
        hdiutil detach -force "$d/disk" > /dev/null 2>&1; rm -f "$d/$n.dmg"
    done
    echo "== $n disks, $busy of them busy at first"; kill $(jobs -p)
fi
exit 0
