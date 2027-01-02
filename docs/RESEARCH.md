# Research: Disk Inventory X and what became of it

What was looked at before building Mac Inventory, in December 2026, and what followed from it.

## The original

[Disk Inventory X](https://www.derlien.com) by Tjark Derlien is free software under the GPL. Version 1.0 came out in 2005,
the last one, 1.3, on 8 December 2019. It's for macOS 10.13 to 10.15 and only for Intel processors, and isn't signed or
notarized. The site says that development won't be resumed and links to successors by other people.

On Apple silicon it needs Rosetta. macOS 27 is [reported](https://www.macrumors.com/2026/09/14/macos-golden-gate-marks-the-end-of-an-era-2/)
to be the last version that includes it for ordinary apps, so the original would stop working with macOS 28.

What it can do, and where that is in Mac Inventory:

| Disk Inventory X | Mac Inventory |
|---|---|
| Window with all volumes, updated when one is mounted | Start screen, plus the home folder, recent folders and drag and drop |
| Three views that stay in sync: files, treemap, kinds | The same three, as sidebar, map and inspector |
| Progress window during a scan | The map itself grows during the scan. The app stays usable |
| Zoom into a folder and out again, animated | The same, plus pinching, a path to click on, back and forward |
| Kind statistics by file type | Nine groups with fixed colours, and the types within each |
| Selection list: all files of a kind, with search | Highlighting on the map, largest files, search across everything |
| Information about an item | Info panel, including what deleting it would really free |
| Physical or logical size, contents of packages, free space, other space | All in the View menu and the toolbar |
| Move to Trash, with a warning on network volumes | ⌘Z puts things back. Not offered on network volumes, which have no Trash |
| Show in Finder, open, scan again (all or one folder) | The same, plus Quick Look and copying the path |
| "Open in Disk Inventory X" in Finder's menu, after installing a plug-in | "Scan with Mac Inventory" in Finder's menu, or drop a folder on the app's icon |
| English, German, French and Spanish | English only so far |
| Creator codes, small fonts, colours per window | Left out. They were about older versions of macOS |

### Why it feels slow

Its scanner ([`FSItem.m`](https://gitlab.com/tderlien/disk-inventory-x)) goes through a disk with one
`NSDirectoryEnumerator` on one thread, and creates several objects for every file. Nothing can be seen until it's done.

## Its successors

Anyone who only needs a working replacement has a choice already:

| | What it is | License |
|---|---|---|
| [Disk Inventory Z](https://github.com/danifunker/disk-inventory-z) | The original's code, brought up to date. macOS 13 or later | GPL |
| [Disk Inventory Xs](https://github.com/diskinv/diskinv) | The original's code, for Apple silicon only | GPL |
| [Disk Inventory Y](https://diskinv.github.io) | Rewritten in Swift by the same people. Apple silicon only | |
| [Disk Inventory NG](https://github.com/surak/diskInventory-NG) | Written in Rust. Also for Windows and Linux | MIT |
| [Disk Inventory Zed](https://github.com/neuralnexus/DiskInventoryZed) | A new SwiftUI app. macOS 13 or later | GPL |

[A discussion among Mac users](https://talk.macpowerusers.com/t/disk-inventory-x-resurrected-as-xs-modernization-and-y-rewrite/47391)
from October 2026 shows that people still like the original and are looking for a well-made modern version.

Mac Inventory isn't based on any of these. Most of them are under the GPL, so none of their code was copied. What was
used are descriptions, screenshots and the way the original behaves.

## What makes a scan fast

- [Measurements by the author of szt](https://urtti.com/szt/why-its-fast) on an M2 Ultra with 667,000 files show how much
  threads help, and when they start to hurt: 12.8 s with one, 3.3 s with four, 2.5 s with eight, but 7.6 s with sixteen.
  `du` took 17.2 s. Efficiency cores didn't help.
- [The author of dumac](https://healeycodes.com/maybe-the-fastest-disk-usage-program-on-macos) found `getattrlistbulk`
  with a buffer of 128 KB to be fastest.
- [An article about APFS](https://dev.to/alicodesdev/what-deleting-a-file-really-frees-on-a-mac-apfs-clones-hard-links-and-icloud-placeholders-41gb)
  explains why deleting a clone may free next to nothing, how to ask for the part that would be freed, and that merely
  looking into an iCloud folder can download it.
- How much of a file's size it has to itself (`ATTR_CMNEXT_PRIVATESIZE`) can also be read for a whole folder at once with
  `getattrlistbulk`, and the answers are the same. But it isn't faster: on GitHub's Macs with macOS 15 and 26, 50,000
  files in `/Applications` took 5.4 to 10.8 s that way, and 4.5 to 6.6 s one by one. Finding the answer is what takes the
  time, not looking up the path. Four threads at the same time need about half as long as one.
- That number isn't the whole truth, as experiments with macOS 15, 26 and 27 have shown:
  - Files that macOS has compressed, such as most of those in apps, have nothing to themselves according to the disk. But
    nobody else uses their space either. The number of clones (`ATTR_CMNEXT_CLONE_REFCNT`) is 0 for them, and at least 1
    for all others.
  - Everything that's in a snapshot has nothing to itself either. With Time Machine, that's nearly every file older than an
    hour. Only files that were cloned at some time have the flag `EF_MAY_SHARE_BLOCKS`. Without it, what the file doesn't
    have to itself has to be in a snapshot.
  - Exact copies have the same `ATTR_CMNEXT_CLONEID`, so it's clear when all of them go together. But once one is changed,
    it counts as a file of its own, and nothing tells that the others still share the rest with it.
- `fs_snapshot_list` names the snapshots of a disk, and doesn't need an administrator. It's `getattrlistbulk` with one more
  option. Their names tell what they're for. Time Machine's own start with `com.apple.TimeMachine.` and a date. Those with
  `.local` at the end are gone after a day. On a disk with APFS that it backs up to, each backup is a snapshot with
  `.backup` at the end, and stays until that disk is full.

## Treemaps

- Bruls, Huizing and van Wijk, [Squarified Treemaps](https://vanwijk.win.tue.nl/stm.pdf): how to avoid thin tiles.
- Van Wijk and van de Wetering, [Cushion Treemaps](https://vanwijk.win.tue.nl/ctm.pdf): shading that shows structure. This
  is the look of the original, through KDirStat.

[How Mac Inventory works](DESIGN.md) describes what was taken from them and what was changed.
