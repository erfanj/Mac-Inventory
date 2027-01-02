# What's new

## 1.1

New:

- The **Clean Up** panel lists what you can probably do without, such as caches, Xcode's builds, and the packages of projects
  that haven't changed for months. It says why, and nothing goes to the Trash until you decide.
- You can select several items, or collect them with ⌘D while you look around, and move them to the Trash together. One ⌘Z
  brings all of them back.
- The map can show how old everything is, and a filter leaves only what's large, old, or both.
- You can save a scan and open it again later. Compare it with a newer one to see what has grown, what's new and what's gone.
- You can export a scan as a table (CSV) or as JSON.
- In the settings, you can choose folders that scans leave out.
- The map follows what you do in Finder. When you empty the Trash, put something back or throw something away there, the
  app knows as soon as you come back to it.
- The Info panel explains the space that isn't in any file, such as snapshots and purgeable space, and leads to the right
  place in System Settings.

Fixed:

- Apps and other compressed files no longer look as if it would free nothing to delete them. The same goes for everything
  that was on the disk when Time Machine last took a snapshot.
- Folders that your Mac needs can't go to the Trash any more, such as your home folder, your Library and whole clouds. What's
  in them can. The same goes for folders with another disk in them.
- If macOS doesn't let the app move something, for example an app from the App Store, the app says so and shows it in Finder,
  which can do it with a password.
- On servers and on disks that can only be read, nothing can go to the Trash. The Info panel now says why.
- If you quit the app right after you've thrown something away, it finishes that first.
- ⌘Z works as soon as something is on its way to the Trash, and if you've taken back several moves, you can do all of them
  again.
- In a narrow window, the map no longer moves when the path below it gets longer, and no folder stays highlighted after the
  pointer has left.
- The app no longer crashes on files that claim to be larger than any disk.
- The start screen shows your other disks even if a server doesn't answer.
- Folders that can't be read no longer look empty, and other disks inside a folder no longer look like empty folders.
- Old Time Machine disks no longer look many times as large as they are. Most of what's there belongs to several backups.
  Now it only counts in the newest of them.
- If something isn't there any more, the app says so when you want to open it, look at it or show it in Finder.
- The app no longer needs more memory each time you scan the same folder again.
- A folder that couldn't be scanned no longer appears under Recent.
- If you open several folders at once, each of them gets a window of its own. Before, the app only took the first one.
- After a restart of your Mac, the window is as large as you left it, and no longer sticks out of a small screen.
- The app no longer freezes when you open thousands of folders in the list at once, with the Option key, or scan again while
  they're open.
- With VoiceOver, you hear where the arrow keys take you on the map and when a scan is done, and you can open the menu of
  the largest items there. The menu with the view options is no longer called “Edit”.
- If you've switched on “Increase contrast”, the names on the map are easier to read. On macOS 27, sizes and other small
  text in the sidebar are darker for everyone.
- On displays without Retina, the names and sizes on the map and in the list are sharp.
- Every button in the toolbar says what it does when the pointer rests on it. Names in the list that are cut off appear in
  full, and so does the path below the map. Explanations no longer stay there after the pointer has left.
- macOS forgets Full Disk Access when you update the app, but leaves the switch in System Settings on. The app now clears
  that old switch when you click “Open System Settings…”, so that you can turn it on again.
- Since macOS 27.3, it takes several steps to allow Full Disk Access. The app shows them next to System Settings. If you don't
  want to allow it, you can hide the hint on the start screen.
- If macOS keeps a disk or folder from the app, such as the backups of Time Machine, the app says what you can do. It no
  longer asks for Full Disk Access because of folders that only macOS itself can read.
- The start screen no longer lists the disk image that the app comes on.
- The Help menu no longer says that there isn't any help. It explains how the app works, and lets you report a problem.

## 1.0.1

- The app only moves something to the Trash if it's still what the scan has found. If something else has taken its place
  since, the app leaves that alone and offers to scan the folder again.
- Before something goes to the Trash, the app says how much space that really frees. Copies, snapshots and files with
  several names can share the same space.
- Files with several names no longer disappear from the map while they're still on the disk, and no longer count twice
  when you scan a single folder again.
- A scan stops as soon as you want it to, even if the disk doesn't answer. What it had already found doesn't come back.
- The window no longer freezes while a disk wakes up or a server is slow.
- If ⌘Z can't bring something back from the Trash, the app says why, and what you can do.
- On some Macs with macOS 27, the app thought that it had Full Disk Access when it didn't. Now it suggests turning it on
  there as well.

## 1.0

The first version. It shows a disk or folder as a map in which every file is a tile, as large as the space it takes up.

- Double-click, pinch or press Return to go into a folder. The path below the map leads back.
- The map is there from the first moment and grows while the disk is still being read.
- Each kind of file has its own colour. Click one in the Kinds panel to see only where those files are.
- You can search by name or extension, or see the largest files in any folder.
- Things can go to the Trash right from the map, the list or the search results. ⌘Z puts them back.
- Files with several names count once. Files in iCloud that aren't on your Mac don't count at all.
- Light and dark mode, the keyboard, VoiceOver, Reduce Motion and Quick Look work the way they do elsewhere on the Mac.
- To start from Finder, right-click a folder and choose **Scan with Mac Inventory**, or drop it on the app's icon.
