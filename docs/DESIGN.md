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
  also when a single folder is scanned again. Names in the Trash come last, because emptying it frees nothing as long as
  there's another one.
- **Folders with several names** only exist on disks with HFS+. Until macOS 11, Time Machine made its backups with them: a
  folder that hadn't changed became another name of the one in the backup before. `LinkedFolders` sees to it that a scan
  reads each of them once. Otherwise, every backup would look as large as the whole Mac. The newest backup shows everything
  it has, and an older one only what's gone since, which is also what deleting the older ones would free. That's why the
  last name counts on these disks, not the first. How many names a folder has is only in `ATTR_DIR_LINKCOUNT`. In
  `st_nlink`, it's the number of folders inside.
- **Other disks** mounted inside the scanned folder are listed but not entered. Scanning the startup disk follows the
  firmlinks to its data volume, so it shows what Finder shows.
- Folders that only exist in **iCloud** are never downloaded. They have no size on disk.
- **Folders to leave out** are listed like other disks, without a look inside. They're chosen in the settings. Comparing
  every path with that list would slow a scan down, so `LeftOutFolders` arranges it like the folders on the disk, and a
  scan only looks for names on the few paths that lead to one of them. Whoever scans such a folder itself gets to see it.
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
volumes on the same disk, local snapshots, purgeable files, and folders that can't be read or are left out.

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
on screen afterwards. Nothing is drawn while nothing changes, and after ten seconds of that, only the picture that's on
screen stays in memory.

For VoiceOver, all of that is one picture. So the map describes its largest tiles as buttons with the same menu that a
right-click opens, and says by itself where the arrow keys go, when a scan is done, and which folder it shows then.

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

White looks best on strong colours, so names are white wherever that has a contrast of at least 2.9, and black on the
others. For people who have switched on “Increase contrast”, a name gets whichever of the two is easier to read. That's 4.6
or more on every colour.

### Colours for age

Instead of kinds, colours can stand for the date when a file was last changed. Dates have an order, so there's only one
hue, in steps of lightness. The oldest files are always furthest from the background, because that's what people look for:
darkest in light mode and brightest in dark mode.

| | Last 7 days | 30 days | 12 months | 1 to 2 years | 2 to 5 years | Over 5 years | No date |
|---|---|---|---|---|---|---|---|
| Light | `57B8E3` | `2199D6` | `007AC1` | `005BA8` | `093C8E` | `11206A` | `C3C6CD` |
| Contrast with the background | 2.0 | 2.9 | 4.2 | 6.2 | 9.3 | 13.3 | |
| Dark | `2C4A96` | `326AB9` | `368CDC` | `51AEF2` | `85CFFB` | `C4ECFE` | `4B4D53` |
| Contrast with the background | 2.1 | 3.2 | 4.9 | 7.1 | 10.1 | 13.7 | |

Each step is about as large as any other (0.09 in OKLab lightness). Ages are seen from the moment of the scan. Otherwise
there would be nothing new in a scan that was saved a month ago.

### Colours for changes

In a comparison, blue stands for less and orange for more, and grey for the same. The stronger the colour, the larger the
part of a file or folder that's different: below 10 %, 33 %, 67 %, and more than that. What's new has the strongest orange.

| | Smaller | | | | Same | | | | Larger | Unknown |
|---|---|---|---|---|---|---|---|---|---|---|
| Light | `1968DA` | `4880D9` | `6F97D7` | `94ACD4` | `C3C6CD` | `D6AB9E` | `E19479` | `EA7A4E` | `F05C04` | `DCDEE4` |
| Dark | `4996F5` | `4D85CE` | `4E74A6` | `4E6381` | `4B4D53` | `7D5B4F` | `A46449` | `CC6B3E` | `F47129` | `333539` |

Steps next to each other are 6 to 10 apart (OKLab × 100), and the two ends 33 or more. With protanopia or tritanopia, the
ends are still 27 apart.

## Filters

`FileFilter` picks files by size and date. What it doesn't pick is dimmed on the map and missing in the numbers, the list
of the largest files and the search results, but still in the list of files on the left. A closed package counts as one
file. A folder that's too small to show its contents, and a tile that stands for many small items, are bright if at least
half of what they stand for is picked. The result is a set with one bit for each item (`NodeSet`), so the map only has to
look things up.

## Saved scans

`SavedScan` keeps a scan in a file with the extension `inventory`: the name, size, date and number of every item, and nothing
of what's in the files. That's about ten bytes for each item. It can be opened again on any Mac, and with the command line
tool.

1. Seven bytes that tell what sort of file it is, and one for the version of the format.
2. A header in JSON, after its length in four bytes: the folder, the date, what couldn't be read, how much room the disk
   had, and the length of every column.
3. The columns, each compressed for itself. All names are next to each other, and so are all sizes, all dates and so on,
   because what's alike gets a lot smaller that way. Numbers only take as many bytes as they need. Dates and the disk's
   numbers for files are stored as the difference to the one before.
4. A checksum of everything before it.

Items are in the same order as in a tree, so the number of items in each folder is enough to put them back together. The
sums of folders aren't stored, because they follow from the files. A later version can add columns that an older one skips.

A file like that can come from anywhere, so nothing in it is taken for granted: not lengths, not sums, not names. Tests
open thousands of damaged files with the right checksum, and use everything that comes out of them. A file is either
refused, or what's in it is as sound as after a scan.

The Trash can't be used with a saved scan, and nothing in it can be measured, because nobody knows what's on the disk by now.

For other programs, `ScanExport` writes a table (CSV) or folders inside folders (JSON).

### Comparing scans

`TreeComparison` goes through two scans at the same time, folder by folder, and matches what's in them by name. Most
folders haven't changed, and then everything is at the same place in both, so that only takes about 15 ms for 200,000
items. Something that was moved is gone from one place and new in another.

What one of the scans couldn't look into says nothing about what has changed there. Otherwise everything in Mail would be
new after someone has turned on Full Disk Access. Such folders are grey, and there's a line for them in the list.

For a whole disk, the sum at the top is what the disk says: it includes space that isn't in any file, such as snapshots.

The earlier scan stays in memory. After something has gone to the Trash or has been scanned again, everything is compared
anew in the background.

## Suggestions

The Clean Up panel lists what someone can probably do without. `SuggestionRules` has the places where such things are, and
`FileTree+Suggestions` finds them in a scan. Nothing else is read for that, so it takes a few milliseconds, and also works
for the home folders of others.

Apps are free to keep something precious even in a cache, and some do. So there are only places for which Apple or the
makers of a tool say that things there can go, and known exceptions are left out. JetBrains' apps and Android Studio keep the
history of local changes in their caches, for example, and Poetry keeps environments there that projects still use. What's
next to a cache stays as well: Hugging Face's models can be downloaded again, but not the key that someone has signed in
with.

- Folders in **projects** are only suggested if the file that a tool makes them from is next to them (`node_modules` and
  `package.json`, for example), and if nothing else in the project has changed for three months. What programs keep for
  themselves isn't a project: packages, hidden folders, and everything in a Library.
- What **doesn't come back** has a section of its own, and isn't part of the sum at the top: backups of iPhones and iPads that
  are older than six months, simulators that weren't used for three months, Docker's disk image, and the Trash.
- Some things have to be deleted with **the program that they belong to**, as long as it's there. Without its files, a
  simulator stays in Xcode's list but can't start any more (tried with Xcode 16, 26 and 27). And moving Docker's disk image
  would be the end of all images, containers and volumes at once. So the panel explains that and opens the program.

Nothing is chosen in advance. Collecting a suggestion puts it with the other collected items, and they only go to the Trash
after the usual question.

### What has to stay

A Library can be the largest thing on the map, and it's easy to take it for something to throw away. macOS protects many
folders that it needs, but not all, and not on every Mac. So `SpecialFolders` marks those without which a Mac or someone's
account doesn't work, and those with everything that's in a cloud. They can't go to the Trash, but what's in them can. Before
something goes there from a cloud, or from a place where apps keep their data, the question says what else that means.

## The app

- `Browser` is the model of one window: the scan, the displayed folder, the selection, search and highlighting. Views only
  read it and call its methods.
- `FileTree` is a value. Work that takes longer than a frame (statistics, search, measuring) gets a copy and runs in the
  background, and its result is dropped if something else was asked for in the meantime.
- The file list and the map are AppKit views. A folder can have a hundred thousand files in it, which SwiftUI's lists
  aren't made for, and the map needs exact control over every frame. Opening many folders in the list is one update.
  Otherwise, AppKit would bring the rows on screen up to date after each of them, and 2,500 folders would take longer
  than anyone wants to wait.
- The window shouldn't wait for a disk, which may be asleep or on the other side of a network. Scanning, free space and
  icons are all looked up in the background. Stopping a scan takes effect at once, even if some of its threads are still
  waiting for an answer. Whatever they find after that isn't shown.
- `FileIcons` also draws icons in the background. Usually, macOS does that when a view is about to appear, and for each
  type of file that a Mac hasn't shown before, it takes a tenth of a second. Because of that, the results of the very
  first search once took two to three seconds to appear.
- A server that doesn't answer any more stops every thread that asks it something, for minutes or forever. Swift only has as
  many threads for tasks as there are processor cores. So work in the background goes to threads of its own
  (`inBackground`), and the start screen asks about each disk separately.
- Of several folders that are opened at once, SwiftUI only passes on the first one. So `FinderService` takes what comes from
  Finder itself, and lets SwiftUI find a window for one after the other: one that's still free, or a new one. Each has to
  wait until the one before it has arrived. Otherwise, a window that's just being made would get both, and only show the
  last one.
- After a restart, macOS brings the windows of apps back. With SwiftUI, they got the size of new windows (seen on macOS 15
  to 27), stuck out of small screens, and after that, the app didn't remember their size any more. They would be empty
  anyway, so the app starts with one window instead, in the place and the size of the last one.
- The inspector is an ordinary column. With SwiftUI's own `inspector`, layout in a narrow window never ended on macOS
  27.0, and macOS stopped the app. `testNarrowWindow` makes sure that this doesn't come back.
- Lists in the inspector lay out all of their rows at once (`ScrollingRows`), so they're kept short. With a lazy stack, the app
  froze on macOS 27.0 when a list became a little longer than the room for it while the pointer was over the window.
- Explanations come from AppKit (`explained(by:)`), and so do names in full that may be cut off (`shownInFull`). With
  SwiftUI's `help`, they stayed for ten seconds if the pointer left with its very first movement, as it often does with small
  buttons, and covered something else (seen on macOS 15 to 27). Only in the toolbar does `help` always work.
- Moving items to the Trash is the only thing that changes files. The app asks before, unless that's turned off in its
  settings, and ⌘Z puts them back. That's possible as soon as they're on their way: all moves wait for the one before.
- What people have asked for happens even if they quit the app right after that, or restart the Mac. An `Errand` stands for
  a file that's being written, or for items on their way to the Trash. As long as there is one, the app doesn't quit, but
  does so by itself once none is left. If something goes wrong, it stays and says so. If someone has closed the window in the
  meantime, the message gets a window of its own. Nobody is trapped if a server doesn't answer any more: whoever asks again
  after a few seconds doesn't have to wait any longer. With `terminateLater`, they couldn't ask again, because macOS disables
  Quit in the menu until it gets an answer. So the app only uses that if the Mac is about to restart or if someone logs out.
  Any other answer would put an end to that. If it takes longer than macOS is willing to wait, the app says no after all.
- People also use Finder. `TrashChanges` finds out what they've thrown away, put back or deleted there. Files keep their
  numbers when they're moved, so a look into the Trash tells which items of a scan are in there now. The app does that after
  each scan and each move, and when someone comes back to the window, but only goes on if the date of the Trash has changed.
  After that, just the Trash and what has come back are scanned again, and everything else keeps its identifier. What's
  thrown away and deleted in Finder before the app gets to look is only noticed by another scan.
- Only Finder can move something that belongs to the system, such as an app from the App Store, because it can ask for a
  password. `NSWorkspace` just returns an error then. So the app explains that, and shows the item in Finder.
- Something else can have taken an item's place since the scan. Right before the app moves it to the Trash, `ScannedItem`
  checks that it's still the same one. Every file and folder has a number that stays the same when it's renamed or
  changed, but not when it's replaced. Only files on USB sticks and memory cards (FAT and exFAT) don't, so there it's
  their size and date that have to match.
- macOS protects the Trash. Any app can move something there, but without Full Disk Access, macOS can keep it from looking
  inside or taking something out again. The app then says what helps. It doesn't ask Finder to do it instead: macOS would
  want to know whether the app may control Finder and get at the documents and data there, and that's far more than it
  takes to put a file back. GitHub's Macs run without this protection, so the tests don't notice it.
- An app can't ask macOS whether it has Full Disk Access. So `FullDiskAccess` tries to open something that's off limits
  without it. So far, `TCC.db` is enough, where macOS keeps these permissions. Apple says that apps can't get at it any more
  since macOS 27, but with the permission, they still can. In case that changes, the app then tries some folders as well.
- Since macOS 27.3, no link leads to the list of apps with Full Disk Access any more, apps don't get on that list by
  trying, and people have to confirm several warnings. `AccessGuide` shows the steps in a small window, which stays in front
  of System Settings and disappears with it. They come from
  [Apple's own page](https://support.apple.com/en-us/149699) and from what others have seen. GitHub's Macs don't have that
  version yet, so the tests ask for the guide with an option, and nobody has followed it on macOS 27.3 so far.
- As long as Apple doesn't know the app, macOS recognizes it by a hash of its code. So after an update, Full Disk Access is
  gone. But the switch in System Settings stays on, and turning it off and on again doesn't help (tried on macOS 15 to 27).
  So when people want to open System Settings after an update, `FullDiskAccess` first makes macOS forget the old switch, with
  `tccutil`, and then puts the app on the list again by trying to read something protected. It only does that once for each
  build. If someone has just turned the switch on, it only counts after a new start, and must stay until then.

## Tests

- The engine's tests run on Linux and on every version of macOS that the app supports. Some use real disk images, snapshots
  and copies, others made-up trees with a lot of chance in them. `Scripts/test-tool.sh` tries the command line tool. In the
  newest version of macOS, they also run with the address and the thread sanitizer, which notice wrong memory accesses and
  threads that get in each other's way. On Linux, the thread sanitizer doesn't understand Swift's `Mutex` and warns about
  code that holds one.
- UI tests click through the app like a person would, in the newest version of macOS. Xcode doesn't let them change any files
  by themselves, only with the app. One of them lets Xcode look for accessibility mistakes on every screen, such as buttons
  without a name.
- Debug versions of the app can use themselves (`App/Testing`). `Scripts/self-test.sh` lets them do that on each version of
  macOS: go from one list to another, do everything at random for a while, scan the whole disk, throw things away with and
  without the app, open several folders at once in windows and tabs, work with a folder that has 50,000 files, ask for Full
  Disk Access after an update, and quit in the middle of something. They fail if the app doesn't answer for too long, or if
  it shows something else in the end than what's on the disk. They also take pictures of what people see on each version.
