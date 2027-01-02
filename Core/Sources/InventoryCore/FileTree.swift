import Foundation

/// Identifies an item in a `FileTree`.
public struct NodeID: Hashable, Sendable {
    public let index: Int

    public init(_ index: Int) { self.index = index }

    /// The scanned folder or volume itself.
    public static let root = NodeID(0)
}

public struct NodeFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16

    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let directory = NodeFlags(rawValue: 1 << 0)
    /// A folder that Finder shows as a single item, such as an app.
    public static let package = NodeFlags(rawValue: 1 << 1)
    public static let symbolicLink = NodeFlags(rawValue: 1 << 2)
    /// A folder whose contents couldn't be listed, so its size is incomplete.
    public static let unreadable = NodeFlags(rawValue: 1 << 3)
    /// The contents live in iCloud (or another provider) and take no space here.
    public static let cloudOnly = NodeFlags(rawValue: 1 << 4)
    /// Another name for a file or folder that is already counted somewhere else in the tree.
    public static let hardLink = NodeFlags(rawValue: 1 << 5)
    /// Another volume is mounted here. It isn't part of this scan.
    public static let mountPoint = NodeFlags(rawValue: 1 << 6)
    /// Not a file: stands for free space or for space that no visible file accounts for.
    public static let synthetic = NodeFlags(rawValue: 1 << 7)
    /// Moved to the Trash since the scan. It keeps its size, but the folders around it don't include that any more.
    public static let removed = NodeFlags(rawValue: 1 << 8)
    /// Protected by macOS, or part of it. Even an administrator can't delete it.
    public static let systemProtected = NodeFlags(rawValue: 1 << 9)
    /// A file with several names (hard links). The other names can also be outside the scanned folder. Folders only have
    /// that on disks with HFS+.
    public static let severalNames = NodeFlags(rawValue: 1 << 10)
    /// A folder that someone didn't want to have scanned. Nobody knows what's in it.
    public static let leftOut = NodeFlags(rawValue: 1 << 11)
    /// A folder that the Mac or someone's account needs. What's in it can go, but not the folder itself.
    public static let essential = NodeFlags(rawValue: 1 << 12)
    /// A folder for what was thrown away.
    public static let trash = NodeFlags(rawValue: 1 << 13)

    /// Each of these means that there can be more in a folder than the scan has found.
    static let incomplete: NodeFlags = [.unreadable, .leftOut, .mountPoint]
}

/// Which of a file's two sizes to use.
public enum SizeMetric: String, Sendable, Codable, CaseIterable {
    /// Space taken up on disk.
    case allocated
    /// Length of the contents.
    case logical
}

/// Everything found by a scan.
///
/// All items live in one flat array rather than in linked objects, so a tree of a million files is a few dozen
/// megabytes and can be walked in milliseconds. The children of a folder are always next to each other, largest
/// first (by allocated size).
///
/// A tree is a value: it can be handed to a background task while the original keeps changing.
public struct FileTree: Sendable {
    public struct Node: Sendable {
        /// Bytes on disk, including everything inside. A file with several hard links counts once.
        public internal(set) var allocated: Int64 = 0
        /// Bytes of content, including everything inside.
        public internal(set) var logical: Int64 = 0
        /// Identifies a file or folder on its volume, whatever its name is. All names of a file have the same number.
        var fileID: UInt64 = 0
        var parent: UInt32 = 0
        var firstChild: UInt32 = 0
        var childCount: UInt32 = 0
        /// Number of files inside, or 1 for a file.
        public internal(set) var fileCount: UInt32 = 0
        var nameOffset: UInt32 = 0
        /// Seconds since 1970. For a folder: when the newest file inside changed.
        public internal(set) var modified: UInt32 = 0
        var nameLength: UInt16 = 0
        /// Index into `FileTree.kinds`.
        public internal(set) var kind: UInt16 = 0
        /// The kind that decides the colour. A folder has the colour of its largest file, a package has its own.
        public internal(set) var tint: UInt16 = 0
        public internal(set) var flags: NodeFlags = []

        public var isDirectory: Bool { flags.contains(.directory) }

        @inline(__always)
        public func size(_ metric: SizeMetric) -> Int64 { metric == .allocated ? allocated : logical }

        @inline(__always)
        var children: Range<Int> { Int(firstChild)..<Int(firstChild) + Int(childCount) }
    }

    public internal(set) var nodes: ContiguousArray<Node>
    var names: ContiguousArray<UInt8>
    public internal(set) var kinds: [FileKind]
    /// Absolute path of the scanned folder.
    public let rootPath: String
    var volume = ScannedVolume()
    /// Whether this was read from a file. Then nobody knows what's on the disk by now, or whether it's the same Mac.
    public internal(set) var isSaved = false
    /// How many nodes don't belong to the tree any more, because another scan has replaced them.
    var leftovers = 0

    public subscript(id: NodeID) -> Node { nodes[id.index] }

    // MARK: Names and paths

    public func name(of id: NodeID) -> String { String(decoding: nameBytes(of: id.index), as: UTF8.self) }

    func nameBytes(of index: Int) -> ContiguousArray<UInt8>.SubSequence {
        let start = Int(nodes[index].nameOffset)
        return names[start..<start + Int(nodes[index].nameLength)]
    }

    /// The absolute path, as the bytes the file system uses. Names aren't guaranteed to be valid Unicode.
    public func pathBytes(of id: NodeID) -> [UInt8] {
        var chain: [Int] = []
        var index = id.index
        while index != 0 {
            chain.append(index)
            index = Int(nodes[index].parent)
        }
        var bytes = Array(rootPath.utf8)
        for index in chain.reversed() {
            if bytes.last != UInt8(ascii: "/") { bytes.append(UInt8(ascii: "/")) }
            bytes.append(contentsOf: nameBytes(of: index))
        }
        return bytes
    }

    public func path(of id: NodeID) -> String { String(decoding: pathBytes(of: id), as: UTF8.self) }

    public func url(of id: NodeID) -> URL {
        let isDirectory = self[id].isDirectory
        return (pathBytes(of: id) + [0]).withUnsafeBufferPointer { buffer in
            buffer.withMemoryRebound(to: CChar.self) {
                URL(fileURLWithFileSystemRepresentation: $0.baseAddress!, isDirectory: isDirectory, relativeTo: nil)
            }
        }
    }

    /// Finds the item at an absolute path, if it's part of this tree.
    public func node(atPath path: String) -> NodeID? { node(atPath: Array(path.utf8)) }

    /// Finds an item again by what `pathBytes` returned for it, perhaps in an earlier tree.
    public func node(atPath path: [UInt8]) -> NodeID? {
        let slash = UInt8(ascii: "/")
        let prefix = rootPath == "/" ? [] : Array(rootPath.utf8)
        guard path.starts(with: prefix) else { return nil }
        let remainder = path.dropFirst(prefix.count)
        guard remainder.isEmpty || remainder.first == slash else { return nil }

        var current = 0
        for wanted in remainder.split(separator: slash) {
            let match = nodes[current].children.first { index in
                Int(nodes[index].nameLength) == wanted.count && !nodes[index].flags.contains(.removed)
                    && nameBytes(of: index).elementsEqual(wanted)
            }
            guard let match else { return nil }
            current = match
        }
        return NodeID(current)
    }

    // MARK: Structure

    public func parent(of id: NodeID) -> NodeID? {
        id.index == 0 ? nil : NodeID(Int(nodes[id.index].parent))
    }

    /// The folders that contain an item, from the scanned folder down to its direct parent.
    public func ancestors(of id: NodeID) -> [NodeID] {
        var result: [NodeID] = []
        var current = id
        while let next = parent(of: current) {
            result.append(next)
            current = next
        }
        return result.reversed()
    }

    public func isInside(_ id: NodeID, _ folder: NodeID) -> Bool {
        var current = id
        while current != folder {
            guard let next = parent(of: current) else { return false }
            current = next
        }
        return true
    }

    /// What's directly inside a folder, leaving out items that were moved to the Trash.
    public func children(of id: NodeID) -> [NodeID] {
        nodes[id.index].children.compactMap { nodes[$0].flags.contains(.removed) ? nil : NodeID($0) }
    }

    /// Whether this is on a server, where nothing can be moved to the Trash.
    public var isOnServer: Bool { !volume.isLocal }

    /// Whether this is on another disk that can only be read, such as a DVD.
    public var isOnReadOnlyDisk: Bool { volume.isReadOnly && !volume.isStartupVolume }

    /// Whether an item can be moved to the Trash.
    public func canMoveToTrash(_ id: NodeID) -> Bool {
        id != .root && !isSaved && volume.hasTrash
            && nodes[id.index].flags.isDisjoint(with: [.systemProtected, .mountPoint, .synthetic, .removed, .essential])
            && !isInTrash(id)
    }

    /// Whether an item can be opened up to show what's inside.
    public func isExpandable(_ id: NodeID, opensPackages: Bool) -> Bool {
        let node = nodes[id.index]
        guard node.childCount > 0 else { return false }
        return opensPackages || !node.flags.contains(.package) || id == .root
    }

    public func kind(of id: NodeID) -> FileKind { kinds[Int(nodes[id.index].kind)] }

    /// The space entries added by `setVolumeSpace`.
    public var syntheticNodes: [NodeID] {
        nodes[0].children.reversed().prefix(2).compactMap { nodes[$0].flags.contains(.synthetic) ? NodeID($0) : nil }
    }
}
