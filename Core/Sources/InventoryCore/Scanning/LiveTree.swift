import Synchronization

/// The tree while it's still being scanned.
///
/// Each folder is listed by exactly one thread. That thread writes the folder's children, then publishes them
/// with a single atomic store. Nothing published changes during the scan apart from the running totals, which are atomic,
/// so other threads can read the tree at any time without stopping the scan.
final class LiveTree: Sendable {
    static let none = UInt32.max

    struct Entry {
        var allocated: Int64 = 0
        var logical: Int64 = 0
        var fileID: UInt64 = 0
        /// Index in `entries` of the containing folder.
        var parent: UInt32 = 0
        var nameOffset: UInt32 = 0
        var modified: UInt32 = 0
        /// Index in `directories`, or `none` for a file.
        var directory: UInt32 = LiveTree.none
        var nameLength: UInt16 = 0
        var kind: UInt16 = 0
        var flags: NodeFlags = []
    }

    struct Directory: ~Copyable {
        /// Index in `entries`.
        var entry: UInt32
        /// Index in `directories` of the containing folder, or `none` for the root.
        var parent: UInt32
        /// First child and number of children in one word. Zero until the folder has been listed.
        let children = Atomic<UInt64>(0)
        let allocated = Atomic<Int64>(0)
        let logical = Atomic<Int64>(0)
        let files = Atomic<Int64>(0)
        let failure = Atomic<Int32>(0)

        init(entry: UInt32, parent: UInt32) {
            self.entry = entry
            self.parent = parent
        }

        var childRange: Range<Int> {
            let packed = children.load(ordering: .acquiring)
            let first = Int(packed >> 32)
            return first..<first + Int(packed & 0xFFFF_FFFF)
        }
    }

    // Virtual address space, not memory: 64 million items in up to 4 GB of names.
    let entries = Arena<Entry>(capacity: 1 << 26)
    let directories = Arena<Directory>(capacity: 1 << 25)
    let names = Arena<UInt8>(capacity: Int(UInt32.max))
    let rootPath: String

    init(rootPath: String, fileID: UInt64) {
        self.rootPath = rootPath
        let bytes = Array((rootPath == "/" ? "/" : rootPath.split(separator: "/").last.map(String.init) ?? rootPath).utf8)
        let name = names.reserve(bytes.count + 1)!
        for (offset, byte) in bytes.enumerated() { (names.base + name + offset).initialize(to: byte) }
        var root = Entry()
        root.fileID = fileID
        root.directory = UInt32(directories.reserve(1)!)
        root.nameOffset = UInt32(name)
        root.nameLength = UInt16(bytes.count)
        root.kind = BuiltInKind.folder.rawValue
        root.flags = .directory
        (entries.base + entries.reserve(1)!).initialize(to: root)
        directories.base.initialize(to: Directory(entry: 0, parent: Self.none))
    }

    /// Adds a finished folder's direct contents to its own total and to those of all folders around it.
    func addToTotals(of directory: Int, allocated: Int64, logical: Int64, files: Int64) {
        guard allocated != 0 || logical != 0 || files != 0 else { return }
        var index = directory
        while true {
            directories.base[index].allocated.add(allocated, ordering: .relaxed)
            directories.base[index].logical.add(logical, ordering: .relaxed)
            directories.base[index].files.add(files, ordering: .relaxed)
            let parent = directories.base[index].parent
            if parent == Self.none { return }
            index = Int(parent)
        }
    }

    func pathBytes(ofDirectory directory: Int) -> [UInt8] { pathBytes(ofEntry: Int(directories.base[directory].entry)) }

    func pathBytes(ofEntry entry: Int) -> [UInt8] {
        var chain: [Int] = []
        var index = entry
        while index != 0 {
            chain.append(index)
            index = Int(entries.base[index].parent)
        }
        var bytes = Array(rootPath.utf8)
        for index in chain.reversed() {
            if bytes.last != UInt8(ascii: "/") { bytes.append(UInt8(ascii: "/")) }
            bytes.append(contentsOf: name(ofEntry: index))
        }
        return bytes
    }

    func name(ofEntry index: Int) -> UnsafeBufferPointer<UInt8> {
        let entry = entries.base[index]
        return UnsafeBufferPointer(start: names.base + Int(entry.nameOffset), count: Int(entry.nameLength))
    }
}
