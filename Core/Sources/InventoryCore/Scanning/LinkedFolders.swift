import Synchronization

/// Makes sure that a folder with several names is only read and counted once.
///
/// Only disks with HFS+ have such folders. Time Machine used to make its backups with them: if nothing in a folder had
/// changed since the last backup, the next one got another name of the same folder. Without this, every backup would look
/// as large as the whole Mac.
///
/// While scanning, a folder is read at whichever name is found first. That depends on timing, so once the scan is done
/// `settle` moves its contents to the name at which `HardLinks` would count a file.
final class LinkedFolders: Sendable {
    /// The numbers of folders that count outside of what's being scanned.
    private let countedElsewhere: Set<UInt64>
    /// Where the contents of each folder are, as positions in `LiveTree.entries`.
    private let places = Mutex<[UInt64: Int]>([:])

    init(countedElsewhere: Set<UInt64> = []) { self.countedElsewhere = countedElsewhere }

    /// Returns whether the folder has to be read at this name.
    func register(fileID: UInt64, entry: Int) -> Bool {
        if countedElsewhere.contains(fileID) { return false }
        return places.withLock { places in
            guard places[fileID] == nil else { return false }
            places[fileID] = entry
            return true
        }
    }

    /// Call only when no thread is scanning any more, and before `HardLinks` does the same: this changes the paths of files.
    func settle(in live: LiveTree) {
        places.withLock { places in
            if places.isEmpty { return }
            var settled: Set<UInt64> = []

            /// Whether a folder counts at this name. That's the first one that someone asks about.
            func counts(_ entry: Int) -> Bool {
                let (number, flags) = (live.entries.base[entry].fileID, live.entries.base[entry].flags)
                guard flags.contains(.severalNames), let place = places[number] else { return true }
                guard settled.insert(number).inserted else { return false }
                if place != entry { live.moveContents(from: place, to: entry) }
                return true
            }

            /// Goes through the folders one level after the other, so the best name of each folder comes up first. Leaves
            /// out the Trash, and returns where it is.
            func visit(_ start: Int, isInTrash: Bool) -> [Int] {
                var (folders, next, trash) = ([start], 0, [Int]())
                while next < folders.count {
                    for entry in live.foldersByName(in: folders[next]) {
                        if !isInTrash, SpecialFolders.isNameOfTrash(live.name(ofEntry: entry)) {
                            trash.append(entry)
                        } else if counts(entry) {
                            folders.append(entry)
                        }
                    }
                    next += 1
                }
                return trash
            }
            for entry in visit(0, isInTrash: false) where counts(entry) { _ = visit(entry, isInTrash: true) }
        }
    }
}

extension LiveTree {
    /// The folders right inside another one. The newest backup comes first.
    fileprivate func foldersByName(in entry: Int) -> [Int] {
        directories.base[Int(entries.base[entry].directory)].childRange
            .filter { entries.base[$0].directory != Self.none }
            .sorted { name(ofEntry: $1).lexicographicallyPrecedes(name(ofEntry: $0)) }
    }

    /// Moves everything that's in a folder to another name of the same folder. So far, nothing is there.
    fileprivate func moveContents(from old: Int, to new: Int) {
        let (full, empty) = (Int(entries.base[old].directory), Int(entries.base[new].directory))
        let (oldParent, newParent) = (directories.base[full].parent, directories.base[empty].parent)
        let allocated = directories.base[full].allocated.load(ordering: .relaxed)
        let logical = directories.base[full].logical.load(ordering: .relaxed)
        let files = directories.base[full].files.load(ordering: .relaxed)
        addToTotals(of: Int(oldParent), allocated: -allocated, logical: -logical, files: -files)

        (entries.base[old].directory, entries.base[new].directory) = (UInt32(empty), UInt32(full))
        (directories.base[full].entry, directories.base[full].parent) = (UInt32(new), newParent)
        (directories.base[empty].entry, directories.base[empty].parent) = (UInt32(old), oldParent)
        for child in directories.base[full].childRange { entries.base[child].parent = UInt32(new) }
        entries.base[old].flags.insert(.hardLink)
        entries.base[new].flags.remove(.hardLink)

        addToTotals(of: Int(newParent), allocated: allocated, logical: logical, files: files)
    }
}
