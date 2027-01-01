/// Several items that someone wants to do something with.
public struct ItemGroup: Sendable, Equatable {
    /// None of them is inside another.
    public let items: [NodeID]
    public let allocated: Int64
    public let logical: Int64
    public let fileCount: Int
    /// The innermost folder that contains all of them.
    public let folder: NodeID
    private let set: Set<NodeID>

    public init() {
        (items, allocated, logical, fileCount, folder, set) = ([], 0, 0, 0, .root, [])
    }

    /// Leaves out what's in the Trash already, and items that are inside others. They go with those anyway.
    public init(_ ids: [NodeID], in tree: FileTree) {
        items = tree.outermost(ids)
        set = Set(items)
        folder = tree.commonFolder(of: items)
        var sum = (allocated: Int64(0), logical: Int64(0), files: 0)
        for id in items {
            sum.allocated += tree[id].allocated
            sum.logical += tree[id].logical
            sum.files += Int(tree[id].fileCount)
        }
        (allocated, logical, fileCount) = sum
    }

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    /// Whether it's one of the items. What's inside them doesn't count.
    public func contains(_ id: NodeID) -> Bool { set.contains(id) }

    public func size(_ metric: SizeMetric) -> Int64 { metric == .allocated ? allocated : logical }
}

extension FileTree {
    /// The same items in the same order, but none twice, none that was moved to the Trash, and none that's inside
    /// another.
    func outermost(_ ids: [NodeID]) -> [NodeID] {
        let all = Set(ids)
        var seen: Set<NodeID> = []
        /// Folders that none of the items contains. There can be a lot of items in the same folder.
        var free: Set<NodeID> = []
        return ids.filter { id in
            guard seen.insert(id).inserted, !self[id].flags.contains(.removed) else { return false }
            var folders: [NodeID] = []
            var current = id
            while let folder = parent(of: current), !free.contains(folder) {
                if all.contains(folder) || self[folder].flags.contains(.removed) { return false }
                folders.append(folder)
                current = folder
            }
            free.formUnion(folders)
            return true
        }
    }

    /// The innermost folder that contains all of these items.
    func commonFolder(of ids: [NodeID]) -> NodeID {
        guard let first = ids.first else { return .root }
        var common = ancestors(of: first)
        for id in ids.dropFirst() {
            // Most of the time, it's in the same folder as the one before.
            if let folder = parent(of: id), folder == common.last { continue }
            let path = ancestors(of: id)
            common = zip(common, path).prefix { $0 == $1 }.map(\.0)
        }
        return common.last ?? .root
    }

    /// The innermost folder that contains some paths, whether or not the items at these paths are known. Nil if none of
    /// them is inside the scanned folder.
    public func folder(aroundPaths paths: [[UInt8]]) -> NodeID? {
        let folders = paths.compactMap { path -> [NodeID]? in
            var end = path.count
            while let slash = path[..<end].lastIndex(of: UInt8(ascii: "/")) {
                if let id = node(atPath: Array(path[..<max(slash, 1)])), self[id].isDirectory {
                    return ancestors(of: id) + [id]
                }
                end = slash
            }
            return nil
        }
        guard let first = folders.first else { return nil }
        return folders.dropFirst().reduce(first) { common, path in
            zip(common, path).prefix { $0 == $1 }.map(\.0)
        }.last
    }

    /// Finds items of an earlier scan again, by their path. The result has nil for those that are gone.
    public func counterparts(of ids: [NodeID], from old: FileTree) -> [NodeID?] {
        guard rootPath == old.rootPath else { return ids.map { _ in nil } }
        var known: [NodeID: NodeID?] = [.root: .root]
        // Going through a folder's names for each item would take too long in a folder with a lot of them.
        var children: [NodeID: [ArraySlice<UInt8>: NodeID]] = [:]
        return ids.map { id in
            var current = NodeID.root
            for step in (old.ancestors(of: id) + [id]).dropFirst() {
                if let match = known[step] {
                    guard let match else { return nil }
                    current = match
                    continue
                }
                if children[current] == nil {
                    let pairs = self.children(of: current).map { (nameBytes(of: $0.index), $0) }
                    children[current] = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
                }
                let match = children[current]?[old.nameBytes(of: step.index)]
                known[step] = .some(match)
                guard let match else { return nil }
                current = match
            }
            return current
        }
    }
}
