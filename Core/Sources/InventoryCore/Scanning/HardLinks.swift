import Synchronization

/// Makes sure that a file with several names is only counted once.
///
/// While scanning, whichever name is found first is counted. That depends on timing, so once the scan is done
/// `settle` moves the size to the name that sorts first. Scanning the same disk twice gives the same result. Names in the
/// Trash come last, because emptying it frees nothing as long as the file has another name.
///
/// On a disk that can have old Time Machine backups, it's the name that sorts last. Each of these backups is in a folder
/// called after its date. This way, the newest one shows everything it has, and an older one only what's gone since. That's
/// also what deleting the older ones would free.
///
/// Files are told apart by their number. No number exists twice in a scan, because a scan stays on one volume. The
/// startup disk has two that look like one, but their numbers don't overlap either, see `ScannedVolume.isSealed`.
final class HardLinks: Sendable {
    private struct File {
        var allocated: Int64
        var logical: Int64
        /// Positions in `LiveTree.entries`. The first one is counted.
        var entries: [Int]
    }

    private final class Shard: Sendable {
        let files = Mutex<[UInt64: File]>([:])
    }

    private let shards = (0..<16).map { _ in Shard() }

    /// Returns whether this is the first name seen for the file.
    func register(fileID: UInt64, entry: Int, allocated: Int64, logical: Int64) -> Bool {
        shards[Int(fileID % 16)].files.withLock { files in
            if files[fileID] == nil {
                files[fileID] = File(allocated: allocated, logical: logical, entries: [entry])
                return true
            }
            files[fileID]!.entries.append(entry)
            return false
        }
    }

    /// Call only when no thread is scanning any more.
    func settle(in live: LiveTree, prefersLast: Bool) {
        for shard in shards {
            shard.files.withLock { files in
                for file in files.values where file.entries.count > 1 {
                    let counted = file.entries[0]
                    let names = file.entries.map { (entry: $0, key: SortKey(live.pathBytes(ofEntry: $0))) }
                    let preferred = names.min { $0.key.isBetter(than: $1.key, prefersLast: prefersLast) }!.entry
                    guard preferred != counted else { continue }
                    move(file, from: counted, to: preferred, in: live)
                }
            }
        }
    }

    private struct SortKey {
        let isInTrash: Bool
        let depth: Int
        let path: [UInt8]

        init(_ path: [UInt8]) {
            let folders = path.split(separator: UInt8(ascii: "/")).dropLast()
            isInTrash = folders.contains { SpecialFolders.isNameOfTrash($0) }
            depth = folders.count
            self.path = path
        }

        func isBetter(than other: SortKey, prefersLast: Bool) -> Bool {
            if isInTrash != other.isInTrash { return other.isInTrash }
            if depth != other.depth { return depth < other.depth }
            return prefersLast ? other.path.lexicographicallyPrecedes(path) : path.lexicographicallyPrecedes(other.path)
        }
    }

    private func directory(containing entry: Int, in live: LiveTree) -> Int {
        Int(live.entries.base[Int(live.entries.base[entry].parent)].directory)
    }

    private func move(_ file: File, from old: Int, to new: Int, in live: LiveTree) {
        live.entries.base[old].allocated = 0
        live.entries.base[old].logical = 0
        live.entries.base[old].flags.insert(.hardLink)
        live.entries.base[new].allocated = file.allocated
        live.entries.base[new].logical = file.logical
        live.entries.base[new].flags.remove(.hardLink)
        live.addToTotals(
            of: directory(containing: old, in: live), allocated: -file.allocated, logical: -file.logical, files: 0)
        live.addToTotals(
            of: directory(containing: new, in: live), allocated: file.allocated, logical: file.logical, files: 0)
    }
}
