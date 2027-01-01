# How Mac Inventory works

Two parts: **`Core`**, a Swift package without any user interface (the scanner, the file tree, the treemap and its
renderer), and **`App`**, the SwiftUI app. `Core` also builds on Linux, apart from a few files that need macOS, so most
of it can be tested without a Mac.

## Scanning

The original goes through a disk one file after another, on one thread. `DiskScanner` does three things differently:

- **Bulk reads.** `getattrlistbulk` returns the names and sizes of many files in one call, so there's much less switching
  between the app and the kernel.
- **Several threads.** Each folder is a piece of work. Threads keep the folders they find for themselves and only share
  them when another thread has nothing to do. A scan starts with one thread per performance core, up to eight. When all
  of them are busy, more would make it slower, because they would wait for each other inside the kernel. But what macOS
  hasn't read recently has to come from the disk, and then most threads just wait for that. So `ThreadPlan` checks every
  20 ms how many cores are busy and how much is being read, and lets up to 24 threads work while the disk is the reason
  for waiting.
- **No object per file.** Threads append to preallocated memory without locks. The result is one flat array, where the
  contents of a folder are next to each other and the largest come first.

What counts:

- **Size on disk** is the default. That's the space a file takes up, which can be more or less than its length.
- A file with several names (**hard links**) counts once, at the name that's inside the fewest folders. If that name is
  moved to the Trash, the file stays on the disk and counts at its next name. `FileTree+HardLinks` takes care of that,
  also when a single folder is scanned again.
- **Other disks** mounted inside the scanned folder are listed but not entered. Scanning the startup disk follows the
  firmlinks to its data volume, so it shows what Finder shows.
- Folders that only exist in **iCloud** are never downloaded. They have no size on disk.
- On network volumes, a slower but more portable way of reading is used, because there are reports of servers that don't
  handle bulk reads properly.
- **APFS clones** share data, so deleting one of them may free less than its size. Finding out takes a question to the disk
  for each file, so it isn't part of the scan. The Info panel does it for the selected items, and so does the question that
  comes up before something is moved to the Trash. `ReclaimableSpace` keeps the answers while the scan is shown, so after a
  change only files that are new have to be looked at. Above 50,000 files, the Info panel leaves it to the person to start
  this.
- **Local snapshots**, such as those that Time Machine makes every hour, keep what's deleted until they're gone as well.
  The disk mixes that up with clones and with compressed files. `FileSharing` tells them apart, and the question mentions
  snapshots if there are any. (More about this in [RESEARCH.md](RESEARCH.md).)

Finding out about free space needs no scan. What's used but wasn't found is shown as "System & hidden space": other
volumes on the same disk, local snapshots, purgeable files, and folders that can't be read.

## The map

`TreemapLayout` divides the area with the "squarified" algorithm, which avoids long thin tiles. Surfaces follow the
"cushion treemap" idea, with changes that make large disks easier to read:

- Folders on the first two levels are separate cards with gaps between them, and large folders have a title.
- Every file gets the same small cushion, however deep it is. In the original approach, bumps get flatter with each
  level until files can't be told apart.
- Items that would be smaller than about 12 square points are merged into one tile. The path bar tells how many there are.
- Apps, photo libraries and other packages are one tile, like in Finder, until **Show Package Contents** is turned on.

`TreemapTransition` matches the tiles of any two layouts by their path. That makes everything move instead of being
replaced: zooming, deleting, scanning again, and even the first scan, where the map grows while the disk is being read.
`TreemapRenderer` draws all tiles with one Metal call. Each tile carries its old and its new place, so a frame of an
animation only needs one new number. `TreemapImage` draws the same picture on the CPU. It's there so that a test can
compare the two.

Titles and names are ordinary layers on top of the tiles. So that text never slides over its tile, both have to change on
screen at the same moment. That's why the tiles aren't drawn into a `CAMetalLayer`, but into memory that then becomes the
contents of an ordinary layer (`TreemapBuffers`), in the Core Animation transaction that also moves the text. With the
Metal layer, the main thread could be stuck for a second while the window server was busy, and old tiles sometimes stayed
on screen afterwards. Nothing is drawn while nothing changes.

## Colours

Each kind of file has a fixed colour that doesn't depend on how much of it there is. Any two tiles can be neighbours, so
the colours were chosen by a search that looked at all pairs, not only at pairs next to each other in the list, and not
only with normal colour vision.

| | Video | Images | Audio | Documents | Apps | Archives | Code | Data | Other |
|---|---|---|---|---|---|---|---|---|---|
| Light | `F85C75` | `E1AD21` | `97016B` | `3E90FF` | `443DBB` | `7F5200` | `329700` | `38CFC4` | `979AA1` |
| Dark | `E37783` | `C29600` | `A22269` | `0486F3` | `6B42C1` | `8A4E00` | `548841` | `16B1B6` | `73767D` |

The smallest distance between any two of them (Euclidean distance in OKLab × 100; above 8 is easy to tell apart, below 6
is hard):

| | Normal vision | Protanopia | Deuteranopia | Tritanopia |
|---|---|---|---|---|
| Light | 15.1 (Data, Other) | 9.7 (Video, Other) | 7.5 (Video, Other) | 9.5 (Audio, Archives) |
| Dark | 12.4 (Code, Other) | 7.0 (Video, Other) | 7.3 (Audio, Other) | 5.2 (Code, Other) |

Colour is never the only way to tell: large files have their name on them, the path bar names whatever is under the
pointer, and the Kinds panel can highlight one kind at a time.

## The app

- `Browser` is the model of one window: the scan, the displayed folder, the selection, search and highlighting. Views only
  read it and call its methods.
- `FileTree` is a value. Work that takes longer than a frame (statistics, search, measuring) gets a copy and runs in the
  background, and its result is dropped if something else was asked for in the meantime.
- The file list and the map are AppKit views. A folder can have a hundred thousand files in it, which SwiftUI's lists
  aren't made for, and the map needs exact control over every frame.
- The window shouldn't wait for a disk, which may be asleep or on the other side of a network. Scanning, free space and
  icons are all looked up in the background. Stopping a scan takes effect at once, even if some of its threads are still
  waiting for an answer. Whatever they find after that isn't shown.
- `FileIcons` also draws icons in the background. Usually, macOS does that when a view is about to appear, and for each
  type of file that a Mac hasn't shown before, it takes a tenth of a second. Because of that, the results of the very
  first search once took two to three seconds to appear.
- The inspector is an ordinary column. With SwiftUI's own `inspector`, layout in a narrow window never ended on macOS
  27.0, and macOS stopped the app. `testNarrowWindow` makes sure that this doesn't come back.
- Moving an item to the Trash is the only thing that changes files. The app asks before, unless that's turned off in its
  settings, and ⌘Z puts the item back.
- Something else can have taken an item's place since the scan. Right before the app moves it to the Trash, `ScannedItem`
  checks that it's still the same one. Every file and folder has a number that stays the same when it's renamed or
  changed, but not when it's replaced. Only files on USB sticks and memory cards (FAT and exFAT) don't, so there it's
  their size and date that have to match.
- macOS protects the Trash. Any app can move something there, but without Full Disk Access, macOS can keep it from looking
  inside or taking something out again. The app then says what helps. It doesn't ask Finder to do it instead: macOS would
  want to know whether the app may control Finder and get at the documents and data there, and that's far more than it
  takes to put a file back. GitHub's Macs run without this protection, so the tests don't notice it.
