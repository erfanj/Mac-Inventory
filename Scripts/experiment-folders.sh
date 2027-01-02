#!/bin/bash
# Temporary. Makes folders with several names on a disk with HFS+, as old Time Machine backups have them.
work="$(mktemp -d)"
sw_vers | tail -2
cat > "$work/probe.c" <<'C'
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <unistd.h>

int main(int count, char **words) {
    if (count == 3) {
        int result = link(words[1], words[2]);
        printf("  link to %s: %d %s\n", words[2], result, result ? strerror(errno) : "");
        return result != 0;
    }
    struct attrlist request = {.bitmapcount = ATTR_BIT_MAP_COUNT};
    request.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_FILEID;
    request.dirattr = ATTR_DIR_LINKCOUNT | ATTR_DIR_MOUNTSTATUS;
    static char buffer[65536];
    int folder = open(words[1], O_RDONLY | O_DIRECTORY), found;
    printf("  in %s:\n", words[1]);
    while ((found = getattrlistbulk(folder, &request, buffer, sizeof buffer, 0)) > 0) {
        char *record = buffer;
        for (int i = 0; i < found; i++) {
            unsigned length;
            memcpy(&length, record, 4);
            char *next = record + 4;
            attribute_set_t returned;
            memcpy(&returned, next, sizeof returned);
            next += sizeof returned;
            attrreference_t name;
            memcpy(&name, next, sizeof name);
            char *text = next + name.attr_dataoffset;
            next += sizeof name;
            unsigned type, links = 999, mount = 999;
            unsigned long long number;
            memcpy(&type, next, 4);
            memcpy(&number, next + 4, 8);
            next += 12;
            if (returned.dirattr & ATTR_DIR_LINKCOUNT) { memcpy(&links, next, 4); next += 4; }
            if (returned.dirattr & ATTR_DIR_MOUNTSTATUS) { memcpy(&mount, next, 4); next += 4; }
            struct stat info = {0};
            fstatat(folder, text, &info, AT_SYMLINK_NOFOLLOW);
            printf("    %s: type %u, number %llu, links %u, mount %u; stat: number %llu, links %u\n", text, type, number,
                   links, mount, info.st_ino, info.st_nlink);
            record += length;
        }
    }
    if (found < 0) printf("    %s\n", strerror(errno));
    return 0;
}
C
clang -o "$work/probe" "$work/probe.c" || exit 1
swift build -q --package-path Core -c release --product inventory 2>&1 | tail -3
tool="$(swift build --package-path Core -c release --show-bin-path)/inventory"
for format in "Journaled HFS+" "HFS+" "Case-sensitive Journaled HFS+" APFS; do
    echo "== $format"
    hdiutil create -quiet -ov -size 200m -fs "$format" -volname Links "$work/image.dmg" || continue
    mkdir -p "$work/disk"
    hdiutil attach -quiet -nobrowse -mountpoint "$work/disk" "$work/image.dmg" || continue
    (
        cd "$work/disk" || exit
        mkdir -p Backups/1/Mac/Users/Sub Backups/2 Backups/3/Mac
        dd if=/dev/urandom of=Backups/1/Mac/Users/a.bin bs=1m count=10 2> /dev/null
        dd if=/dev/urandom of=Backups/1/Mac/Users/Sub/b.bin bs=1m count=5 2> /dev/null
        "$work/probe" Backups/1/Mac Backups/2/Mac
        "$work/probe" Backups/1/Mac/Users Backups/3/Mac/Users
        "$work/probe" Backups/1/Mac/Users/Sub Backups/3/Mac/Sub
        for folder in . Backups/1 Backups/2 Backups/3/Mac Backups/2/Mac; do "$work/probe" "$folder"; done
        echo "  du: $(du -sm Backups)"
        df -m . | tail -1
        "$tool" --help 2>&1 | head -30 > "$work/help.txt"
        "$tool" "$work/disk/Backups" 2>&1 | head -25
    )
    hdiutil detach -quiet "$work/disk" || hdiutil detach -force "$work/disk"
done
cat "$work/help.txt"
