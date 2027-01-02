# Mac Inventory

See what's taking up space on your Mac, and get rid of it.

Mac Inventory shows a disk or folder as a map in which every file is a tile. The larger the file, the larger its tile.
It's a new app in the spirit of [Disk Inventory X](https://www.derlien.com), which was last updated in 2019 and only
exists for Intel Macs. This one is written from scratch in Swift for current Macs.

**[Website and download](https://erfanj.github.io/mac-inventory/)**

![Mac Inventory showing a folder, with its files on the left, the map next to them, and the kinds of files on the right](docs/images/map-light.webp)

## What it does

- **Scans quickly.** It reads many folders at a time and asks the system about many files at once. The map is there from
  the first moment and grows while the disk is still being read.
- **A map you can move through.** Double-click, pinch or press Return to go into a folder, and everything grows into its
  new place. The path below the map leads back.
- **Colour means something.** Videos, images, apps, code and so on each have a fixed colour. Click one in the Kinds panel
  to see only where those files are. Or let the colours show how old everything is.
- **Finds things.** Search by name or extension, see the largest files in any folder, or only look at what's large, old, or
  both.
- **Knows what can go.** The Clean Up panel lists what you can probably do without, such as caches, Xcode's builds and the
  packages of projects that you haven't touched for months. It says why, and leaves the decision to you.
- **Cleans up safely.** Select several things, or collect them while you look around, and move them to the Trash together.
  ⌘Z puts them back. Nothing is ever deleted right away, and whatever was replaced since the scan is left alone.
- **Shows what has changed.** Save a scan, and compare it with a later one. The map then shows what has grown, what's new
  and what has become smaller. You can also export a scan as a table (CSV) or as JSON.
- **Tells the truth about sizes.** Files with several names count once, and files in iCloud that aren't on your Mac don't
  count at all. Before anything goes to the Trash, the app says when that would free less than its size, for example
  because a copy shares the same data.
- **Fits in.** Light and dark mode, the keyboard, VoiceOver, Reduce Motion and Quick Look all work the way they do
  elsewhere on the Mac. To start from Finder, right-click a folder and choose **Scan with Mac Inventory**, or drop the
  folder on the app's icon or into its window. If there are several, each of them gets a window of its own.

![A search for "final" in dark mode, with everything else on the map darkened](docs/images/search-dark.webp)

## How fast is it?

Reading a folder with 137,005 files, the inside of Xcode:

| | First time | Again |
|---|---|---|
| Mac Inventory | 1.1 s | 0.6 s |
| Mac Inventory, limited to one thread | 3.2 s | 2.1 s |
| One file after another, like Disk Inventory X | 5.8 s | 4.8 s |
| `du` | 6.0 s | 3.6 s |

These are medians, measured on a virtual Mac at GitHub (five performance cores of an M2 Pro, macOS 27.0). macOS remembers
what was read recently, and `purge` made it forget that before each "first time". The whole disk of such a Mac, with 1.66
million files, took about 25 s the first time. To compare them on your own Mac, use
`Scripts/compare-speed.sh /Applications`.

## Install

You need a Mac with Apple silicon and macOS 15 or later (tested on 15.8, 26.7 and 27.0).

1. Download the disk image from [the website](https://erfanj.github.io/mac-inventory/), open it, and drag
   **Mac Inventory** into **Applications**.
2. Open the app. It isn't notarized by Apple yet, so macOS stops it the first time. Click **Done**.
3. In **System Settings › Privacy & Security**, scroll down to the message about Mac Inventory and click **Open Anyway**.
   Click it once more when macOS asks, then enter your password. After that, the app opens like any other.

### Build it yourself

With Xcode 27, this puts **Mac Inventory** into the `build` folder:

```sh
git clone https://github.com/erfanj/Mac-Inventory.git
cd Mac-Inventory
Scripts/build-app.sh
```

You can also open `MacInventory.xcodeproj` and press Run.

### Full Disk Access

macOS doesn't let apps look into some folders, such as Mail's or those of other apps. To include them in a scan, allow it in
**System Settings › Privacy & Security › Full Disk Access**. The app works without that too, and tells you which folders
it couldn't read. The Trash is one of the places that macOS protects, so ⌘Z may also need this permission to take something
out of it again.

Since macOS 27.3, that takes a few steps. The app shows them to you next to System Settings:

1. Under **Privacy & Security**, click **Full Disk Access**.
2. Turn on **Mac Inventory**. If it isn't on the list, click **+** and choose it.
3. Click **Bypass System Protections**, and then **OK** next to each warning. The warnings say what apps could do with this.
   With Mac Inventory, nothing ever leaves your Mac.
4. Click **Turn On Full Disk Access**, and enter your password.
5. If your Mac quits Mac Inventory, open it again.

If you'd rather choose only some folders, scan your home folder first. The app then lists those that it couldn't read.

Apple doesn't know the app yet, so macOS takes each new version for another app and forgets this permission. After an
update, allow it again with the button **Open System Settings…** in the app. That button also clears the old switch, which
macOS leaves on although it no longer counts.

The same goes for each new build if you build the app yourself. To avoid that, choose your own team in Xcode under
**Signing & Capabilities**.

## Keyboard

| | |
|---|---|
| Arrow keys | Select the next tile in that direction |
| ⌘+ and ⌘- | Zoom in towards the selection, and out again |
| ⌘0 | Show everything |
| Escape | Stop a scan. Otherwise deselect, and then zoom out |
| ⌘[ and ⌘] | Back and forward |
| ⌘U | Select the enclosing folder |
| Space | Quick Look |
| ⇧ with arrow keys, ⌘-click | Select several items |
| ⌘D | Collect the selected items |
| ⌘F, then ↓ | Search, then go to the results |
| ⌥⌘I | Show or hide the inspector |
| ⌘O, ⌘R | Scan a folder, scan again |
| ⌘S, ⇧⌘O | Save a scan, open a saved one |
| ⌘⌫, ⌘Z | Move to the Trash, put back |

## For developers

- `App` is the app, `Core` the engine as a Swift package, and `UITests` drive the real app. [How it works](docs/DESIGN.md)
  explains the scanner, the map and the choice of colours.
- `site` is the website. It needs no build step: `python3 -m http.server --directory site` shows it. To publish a change,
  copy the files to `mac-inventory` in [erfanj.github.io](https://github.com/erfanj/erfanj.github.io).
- `site/inside` shows what popular Mac apps are made of. `Scripts/weigh-apps.py ~/Apps` measures them anew, on Linux too. The
  numbers in the page's text have to be changed by hand.
- To publish a new version, set its number in the Xcode project, write what's new into [CHANGELOG.md](CHANGELOG.md), and
  merge that into `main`. Then start the workflow **CI** on GitHub with **Publish this version**. Once all tests have
  passed, the version is among the [releases](https://github.com/erfanj/Mac-Inventory/releases). The website always
  offers the newest one.
- `swift test --package-path Core` runs the engine's tests, on Linux too.
- `swift run --package-path Core -c release inventory ~/Downloads` scans a folder from the command line. With `--help`, it
  says what else it can do: save a scan, compare it with an earlier one, list what you can probably do without, or draw the
  map.
- `swift Scripts/make-demo-folder.swift ~/Demo` creates a folder with made-up files to try things on. They look large but
  take almost no time to create.

## License

[MIT](LICENSE). Use it, change it and share it, as long as the copyright notice stays with it.

---

Made by [@erfanj](https://github.com/erfanj)  
The Basics Well Made Series
