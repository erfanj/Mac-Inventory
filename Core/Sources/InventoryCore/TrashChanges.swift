import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// What has happened in the Trash since a scan, or since the last look into it.
///
/// People don't only throw things away with this app. They also do that in Finder, and that's where they empty the Trash
/// or put something back. If nobody noticed, the map would show things that are gone.
public struct TrashChanges: Sendable {
    /// Items that are in the Trash now.
    public private(set) var gone: [NodeID] = []
    /// Items that were moved to the Trash and are back where they were. Folders come before what's in them.
    public private(set) var returned: [NodeID] = []
    /// What's in some folders now. One is the Trash, if it's part of the scan and the app may look into it. The others are
    /// back from there, and something may have happened to them in the meantime.
    public private(set) var scans: [(folder: NodeID, result: ScanResult)] = []
    /// The tree with all of these changes. Only items inside the folders that were scanned have new identifiers.
    public private(set) var tree: FileTree

    public var isEmpty: Bool { gone.isEmpty && returned.isEmpty && scans.isEmpty }

    /// Asks the disk.
    ///
    /// - Parameters:
    ///   - path: Where things from this scan go when someone throws them away.
    ///   - leftOut: Folders that no scan looks into.
    public static func find(
        in tree: FileTree, trash path: String, leavingOut leftOut: [String] = []
    ) async -> TrashChanges {
        var (changes, folders) = await inBackground { () -> (TrashChanges, [NodeID]) in
            var changes = TrashChanges(tree: tree)
            // If the whole disk is gone, that doesn't mean that someone has thrown away what's on it.
            guard [.same, .holdsDisk].contains(tree.scannedItem(.root).status()) else { return (changes, []) }
            changes.followItems(trash: path)
            let folders = changes.tree.outermost(changes.returned).filter { tree[$0].isDirectory }
            return (changes, folders + (changes.tree.node(atPath: path).map { [$0] } ?? []))
        }
        for folder in folders where !tree[folder].flags.contains(.leftOut) {
            let scanner = await inBackground { DiskScanner(path: tree.path(of: folder), leavingOut: leftOut) }
            guard let result = try? await scanner.run() else { continue }
            changes = await inBackground { [changes] in
                var changes = changes
                changes.add(result, of: folder)
                return changes
            }
        }
        return changes
    }

    private init(tree: FileTree) { self.tree = tree }

    /// Looks for items that someone has thrown away or put back.
    private mutating func followItems(trash path: String) {
        let back = Self.items(tree.removedItems, in: tree, thatAre: .same)
        returned = back.map { (id: $0, depth: tree.ancestors(of: $0).count) }.sorted { $0.depth < $1.depth }.map(\.id)
        let found = tree.items(withNumbers: Self.fileNumbers(in: path), outside: path)
        gone = tree.outermost(Self.items(found, in: tree, thatAre: .missing))
        _ = tree.remove(gone)
        tree.restore(returned)
    }

    private mutating func add(_ result: ScanResult, of folder: NodeID) {
        if tree.hasSameContents(in: folder, as: result.tree) { return }
        scans.append((folder, result))
        tree.replaceContents(of: folder, with: result.tree)
    }

    private static func items(_ ids: [NodeID], in tree: FileTree, thatAre status: ScannedItem.Status) -> [NodeID] {
        zip(ids, ScannedItem.statuses(of: ids.map(tree.scannedItem))).filter { $0.1 == status }.map(\.0)
    }

    /// The numbers of everything right inside a folder. Files and folders keep theirs when they're moved.
    private static func fileNumbers(in folder: String) -> Set<UInt64> {
        guard let stream = opendir(folder) else { return [] }
        defer { closedir(stream) }
        var numbers: Set<UInt64> = []
        while let item = readdir(stream) { numbers.insert(UInt64(item.pointee.d_ino)) }
        return numbers
    }
}

extension FileTree {
    /// Whether something still belongs to the tree. It doesn't if it was moved to the Trash, alone or with a folder around
    /// it, or if another scan has found something else there.
    public func contains(_ id: NodeID) -> Bool { state(of: id) == .listed }

    /// Whether there's still a place for an item in the tree, even if it's in the Trash now.
    public func hasPlace(for id: NodeID) -> Bool { state(of: id) != .replaced }

    enum State { case listed, removed, replaced }

    func state(of id: NodeID) -> State {
        var (index, isRemoved) = (id.index, false)
        while index != NodeID.root.index {
            let parent = Int(nodes[index].parent)
            guard nodes[parent].children.contains(index) else { return .replaced }
            isRemoved = isRemoved || nodes[index].flags.contains(.removed)
            index = parent
        }
        return isRemoved ? .removed : .listed
    }

    /// Everything that was moved to the Trash since the scan.
    fileprivate var removedItems: [NodeID] {
        nodes.indices.filter { nodes[$0].flags.contains(.removed) && state(of: NodeID($0)) == .removed }.map(NodeID.init)
    }

    /// Items that have one of some numbers, but aren't inside a folder.
    fileprivate func items(withNumbers numbers: Set<UInt64>, outside path: String) -> [NodeID] {
        if numbers.isEmpty { return [] }
        let folder = node(atPath: path)
        return nodes.indices.filter { numbers.contains(nodes[$0].fileID) }.map(NodeID.init).filter { id in
            contains(id) && !self[id].flags.contains(.synthetic) && folder.map { !isInside(id, $0) } ?? true
        }
    }

    /// Whether another scan of a folder has found what's in the tree already, as far as the outermost items and the sizes
    /// tell.
    fileprivate func hasSameContents(in folder: NodeID, as fresh: FileTree) -> Bool {
        func items(of folder: NodeID, in tree: FileTree) -> [UInt64: [UInt8]] {
            let items = tree.children(of: folder).map { (tree[$0].fileID, Array(tree.nameBytes(of: $0.index))) }
            return Dictionary(items, uniquingKeysWith: { first, second in first + second })
        }
        let (old, new) = (self[folder], fresh[.root])
        return (old.allocated, old.logical, old.fileCount) == (new.allocated, new.logical, new.fileCount)
            && old.flags.contains(.unreadable) == new.flags.contains(.unreadable)
            && items(of: folder, in: self) == items(of: .root, in: fresh)
    }
}
