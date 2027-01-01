import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Remembers which file or folder a scan has found at a path.
///
/// Time passes between a scan and the moment when someone does something with an item. Meanwhile, something else can
/// have taken its place.
public struct ScannedItem: Sendable {
    public enum Status: Sendable, Equatable {
        /// It's still the same file or folder. What's in it may have changed.
        case same
        /// Something else is there now.
        case replaced
        case missing
        /// It's still the same folder, but another disk is mounted in it. Whatever happens to the folder, people don't
        /// expect that to happen to everything on that disk.
        case holdsDisk
        /// The disk doesn't tell.
        case unknown(errorNumber: Int32)
    }

    /// The identifier in the tree of that scan.
    public let id: NodeID
    /// The absolute path, as the bytes the file system uses.
    public let path: [UInt8]
    /// If the name isn't valid Unicode, this can lead to another item, or nowhere. `status` notices that.
    public let url: URL
    private let node: FileTree.Node
    private let rootPath: String
    private let volume: ScannedVolume

    init(_ id: NodeID, in tree: FileTree) {
        self.id = id
        path = tree.pathBytes(of: id)
        url = tree.url(of: id)
        node = tree[id]
        rootPath = tree.rootPath
        volume = tree.volume
    }

    /// Looks at what's there now. That can take a while, for example if the disk is asleep.
    public func status() -> Status { Self.statuses(of: [self])[0] }

    /// Looks whether the item is somewhere else on the same disk now, for example in its Trash.
    public func status(at url: URL) -> Status { status(at: url, isOnSameVolume: isOnSameVolume) }

    /// The status of several items of the same scan.
    public static func statuses(of items: [ScannedItem]) -> [Status] {
        // There can be thousands, and it's the same disk for all of them.
        guard let isOnSameVolume = items.first?.isOnSameVolume else { return [] }
        let mountPoints = Volume.mountPoints()
        return items.map { item in
            let status = item.status(at: item.url, isOnSameVolume: isOnSameVolume)
            return status == .same && item.contains(anyOf: mountPoints) ? .holdsDisk : status
        }
    }

    private func contains(anyOf paths: [[UInt8]]) -> Bool {
        guard node.isDirectory else { return false }
        let start = path + [UInt8(ascii: "/")]
        return paths.contains { $0.starts(with: start) }
    }

    private func status(at url: URL, isOnSameVolume: Bool) -> Status {
        var info = stat()
        let error = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return ENOENT }
            return lstat(path, &info) == 0 ? 0 : errno
        }
        switch error {
        case 0: return isOnSameVolume && isSame(as: info) ? .same : .replaced
        case ENOENT, ENOTDIR: return .missing
        default: return .unknown(errorNumber: error)
        }
    }

    private func isSame(as info: stat) -> Bool {
        let type = info.st_mode & S_IFMT
        guard node.isDirectory == (type == S_IFDIR), node.flags.contains(.symbolicLink) == (type == S_IFLNK) else {
            return false
        }
        // Folders like /Users lead from one volume of the startup disk to the other, and have a number on both.
        if volume.isSealed(node.fileID) { return true }
        if node.isDirectory || volume.hasLastingNumbers { return UInt64(info.st_ino) == node.fileID }
        // The number doesn't tell anything here. It can even be that of a file that's gone.
        #if canImport(Darwin)
        let modified = info.st_mtimespec.tv_sec
        #else
        let modified = info.st_mtim.tv_sec
        #endif
        return UInt32(clamping: modified) == node.modified && Int64(info.st_size) == node.logical
    }

    /// Memory cards from two cameras of the same model have the same name and the same folders, down to their numbers.
    private var isOnSameVolume: Bool {
        guard let before = volume.identifier, let now = ScannedVolume(containing: rootPath).identifier else {
            return true
        }
        return before == now
    }
}

extension FileTree {
    public func scannedItem(_ id: NodeID) -> ScannedItem { ScannedItem(id, in: self) }

    /// The innermost folder around some items that's still the one that was scanned. Scanning it again shows what
    /// happened to them.
    public func unchangedFolder(around ids: [NodeID]) -> NodeID {
        let folder = commonFolder(of: ids)
        return (ancestors(of: folder) + [folder]).last { [.same, .holdsDisk].contains(scannedItem($0).status()) } ?? .root
    }
}
