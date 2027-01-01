/// What has changed between two scans of the same folder.
///
/// Items are the same if they have the same path. So something that was moved is gone from one place and new in another.
public struct TreeComparison: Sendable {
    /// What happened to an item since the earlier scan.
    public enum Change: UInt8, CaseIterable, Sendable, Identifiable {
        case new, larger, smaller
        /// It's not there any more, so there's nothing to see of it on a map.
        case gone
        case same
        /// Nobody knows, because one of the scans didn't look there or couldn't.
        case unknown

        public var id: Self { self }

        public var title: String {
            switch self {
            case .new: "New"
            case .larger: "Larger"
            case .smaller: "Smaller"
            case .gone: "Gone"
            case .same: "Unchanged"
            case .unknown: "Not Compared"
            }
        }
    }

    public let earlier: FileTree
    /// For each item of the later scan, its number in the earlier one.
    private let counterparts: ContiguousArray<UInt32>
    /// What's gone, by the folder in the later scan where it was. Only has the topmost items, not what was in them.
    private let gone: [Int: [Int]]

    /// Stands for an item that's new.
    private static let none = UInt32.max
    private static let unknown = UInt32.max - 1

    /// Returns nil if the scans have no folder in common. With millions of items, this takes a second or so.
    public init?(of tree: FileTree, with earlier: FileTree) {
        // One scan can be about a part of the other.
        let start: (old: Int, new: Int)
        if let root = earlier.node(atPath: tree.rootPath) {
            start = (root.index, 0)
        } else if let root = tree.node(atPath: earlier.rootPath) {
            start = (0, root.index)
        } else {
            return nil
        }
        guard earlier.nodes[start.old].isDirectory else { return nil }

        var counterparts = ContiguousArray(repeating: Self.unknown, count: tree.nodes.count)
        var gone: [Int: [Int]] = [:]
        var stack = [start]
        while let (old, new) = stack.popLast() {
            // A list that isn't complete says nothing about what's missing from it.
            if earlier.nodes[old].isIncomplete || tree.nodes[new].isIncomplete { continue }
            counterparts[new] = UInt32(old)
            var matches = Self.match(childrenOf: old, in: earlier, withThoseOf: new, in: tree)
            for (oldChild, newChild) in matches.pairs {
                if tree.nodes[newChild].isDirectory {
                    stack.append((oldChild, newChild))
                } else {
                    counterparts[newChild] = UInt32(oldChild)
                }
            }
            if !matches.gone.isEmpty { gone[new] = matches.gone }
            // Everything in a new folder is new as well.
            while let item = matches.new.popLast() {
                counterparts[item] = Self.none
                matches.new.append(contentsOf: tree.nodes[item].children)
            }
        }
        self.earlier = earlier
        self.counterparts = counterparts
        self.gone = gone
    }

    /// A comparison that knows nothing yet. It can take the place of a real one until that's done.
    public init(waitingFor earlier: FileTree) {
        self.earlier = earlier
        (counterparts, gone) = ([], [:])
    }

    private typealias Matches = (pairs: [(old: Int, new: Int)], new: [Int], gone: [Int])

    /// Finds the items that two folders both have.
    private static func match(
        childrenOf old: Int, in earlier: FileTree, withThoseOf new: Int, in tree: FileTree
    ) -> Matches {
        var matches: Matches = ([], [], [])
        var oldChildren = earlier.nodes[old].children
        var newChildren = tree.nodes[new].children
        matches.pairs.reserveCapacity(min(oldChildren.count, newChildren.count))

        func isSame(_ old: Int, _ new: Int) -> Bool {
            earlier.nodes[old].isDirectory == tree.nodes[new].isDirectory
                && earlier.nodes[old].nameLength == tree.nodes[new].nameLength
                && earlier.nameBytes(of: old).elementsEqual(tree.nameBytes(of: new))
        }
        // Most folders haven't changed, or not much. Then the same items are at the same places.
        while let oldChild = oldChildren.first, let newChild = newChildren.first,
            earlier.nodes[oldChild].isListed, tree.nodes[newChild].isListed, isSame(oldChild, newChild)
        {
            matches.pairs.append((oldChild, newChild))
            oldChildren.removeFirst()
            newChildren.removeFirst()
        }
        if oldChildren.isEmpty, newChildren.isEmpty { return matches }

        var rest: [Name: Int] = Dictionary(minimumCapacity: oldChildren.count)
        for child in oldChildren where earlier.nodes[child].isListed {
            rest[Name(bytes: earlier.nameBytes(of: child), isFolder: earlier.nodes[child].isDirectory)] = child
        }
        for child in newChildren where tree.nodes[child].isListed {
            let name = Name(bytes: tree.nameBytes(of: child), isFolder: tree.nodes[child].isDirectory)
            if let match = rest.removeValue(forKey: name) {
                matches.pairs.append((match, child))
            } else {
                matches.new.append(child)
            }
        }
        matches.gone = rest.values.sorted()
        return matches
    }

    /// A folder isn't the same as a file that had its name before.
    private struct Name: Hashable {
        let bytes: ContiguousArray<UInt8>.SubSequence
        let isFolder: Bool
    }

    // MARK: One item

    /// How large an item was: 0 if it wasn't there, and nil if nobody knows.
    public func earlierSize(of id: NodeID, _ metric: SizeMetric) -> Int64? {
        // Items can have been added to the tree since the comparison.
        guard id.index < counterparts.count else { return nil }
        switch counterparts[id.index] {
        case Self.unknown: return nil
        case Self.none: return 0
        case let number: return earlier.nodes[Int(number)].size(metric)
        }
    }

    public func change(of id: NodeID, in tree: FileTree, _ metric: SizeMetric) -> Change {
        guard let before = earlierSize(of: id, metric) else { return .unknown }
        if counterparts[id.index] == Self.none { return .new }
        let now = tree.nodes[id.index].size(metric)
        return now == before ? .same : now > before ? .larger : .smaller
    }

    /// What has happened to some items as a whole. The share is the part that's new, or the part of what was there that's
    /// gone. It goes from 0 to 1.
    public func change(of ids: [NodeID], in tree: FileTree, _ metric: SizeMetric) -> (change: Change, share: Double) {
        var (now, before) = (Int64(0), Int64(0))
        var changes: Set<Change> = []
        for id in ids {
            let change = change(of: id, in: tree, metric)
            guard change != .unknown else { continue }
            changes.insert(change)
            now += tree.nodes[id.index].size(metric)
            before += earlierSize(of: id, metric) ?? 0
        }
        if changes.isEmpty { return (.unknown, 0) }
        if now == before { return (changes == [.new] ? .new : .same, 0) }
        let share = Double(abs(now - before)) / Double(max(now, before))
        return (changes == [.new] ? .new : now > before ? .larger : .smaller, share)
    }
}

extension FileTree.Node {
    /// Whether there can be more in a folder than the scan has found.
    fileprivate var isIncomplete: Bool { !flags.isDisjoint(with: [.unreadable, .leftOut, .mountPoint]) }
    /// Whether it's a file or folder that's still there.
    fileprivate var isListed: Bool { flags.isDisjoint(with: [.removed, .synthetic]) }
}

// MARK: - Summaries

extension TreeComparison {
    /// Everything that the same happened to.
    public struct Total: Sendable, Hashable, Identifiable {
        public let change: Change
        /// How much more space it needs than before, which is less than 0 if it needs less. What's the same, or what nobody
        /// knows about, counts with its size.
        public internal(set) var bytes: Int64 = 0
        public internal(set) var files = 0

        public var id: Change { change }
    }

    /// A file that has changed, or a folder that's new or gone as a whole.
    public struct Item: Sendable, Hashable, Identifiable {
        public enum ID: Sendable, Hashable {
            case current(NodeID)
            /// Something that's gone. Only the earlier scan has it.
            case earlier(NodeID)
        }

        public let id: ID
        public let change: Change
        /// How much more space it needs than before.
        public let difference: Int64
    }

    public struct Summary: Sendable {
        /// In the order of `Change`, without those that nothing happened to.
        public var totals: [Total]
        /// Largest changes first, at most as many as asked for.
        public var items: [Item]
        /// How much more space is used that isn't in any file. Nil if that isn't known, because the scans aren't both about
        /// a whole disk.
        public var otherSpace: Int64?
        /// How much more space everything needs than before, as far as that's known. For a whole disk, it always is.
        public var difference: Int64
    }

    /// Sums up what has changed inside a folder of the later scan. Closed packages count as one file.
    ///
    /// - Parameters:
    ///   - wanted: What has to have happened to an item for it to be listed. Everything counts for the totals.
    ///   - isIncluded: Whether a file counts. Nil if all do.
    public func summary(
        of tree: FileTree, in folder: NodeID, metric: SizeMetric, opensPackages: Bool, limit: Int,
        listing wanted: Change? = nil, where isIncluded: ((Item.ID) -> Bool)? = nil
    ) -> Summary {
        var totals = Change.allCases.map { Total(change: $0) }
        // Keeps the largest changes with the smallest of them on top, ready to be replaced.
        var largest = Heap<Item>()

        func add(_ change: Change, _ bytes: Int64, files: Int = 1) {
            totals[Int(change.rawValue)].bytes += bytes
            totals[Int(change.rawValue)].files += files
        }
        func list(_ id: Item.ID, _ change: Change, _ difference: Int64) {
            let size = Int64(clamping: difference.magnitude)
            guard size > 0, wanted == nil || wanted == change else { return }
            largest.insert(Item(id: id, change: change, difference: difference), priority: -size)
            if largest.count > limit { _ = largest.popLargest() }
        }
        /// Something that's new or gone is listed as a whole.
        func addAll(_ item: Int, _ change: Change) {
            let isGone = change == .gone
            func id(_ index: Int) -> Item.ID { isGone ? .earlier(NodeID(index)) : .current(NodeID(index)) }
            var (bytes, files) = (Int64(0), 0)
            (isGone ? earlier : tree).visitFiles(in: NodeID(item), opensPackages: opensPackages) { index, node in
                guard isIncluded?(id(index)) ?? true else { return }
                bytes += node.size(metric)
                files += 1
            }
            if isGone { bytes = -bytes }
            add(change, bytes, files: files)
            list(id(item), change, bytes)
        }
        func addFile(_ index: Int) {
            let id = NodeID(index)
            guard isIncluded?(.current(id)) ?? true else { return }
            let (now, change) = (tree.nodes[index].size(metric), change(of: id, in: tree, metric))
            switch change {
            case .larger, .smaller:
                let difference = now - (earlierSize(of: id, metric) ?? 0)
                add(change, difference)
                list(.current(id), change, difference)
            default: add(change, now)
            }
        }

        func isOpen(_ node: FileTree.Node) -> Bool {
            node.isDirectory && (opensPackages || !node.flags.contains(.package))
        }
        var stack: [Int] = []
        if folder == .root || isOpen(tree[folder]) { stack.append(folder.index) } else { addFile(folder.index) }
        while let index = stack.popLast() {
            for item in gone[index] ?? [] { addAll(item, .gone) }
            for child in tree.nodes[index].children where tree.nodes[child].isListed {
                if change(of: NodeID(child), in: tree, metric) == .new {
                    addAll(child, .new)
                } else if isOpen(tree.nodes[child]) {
                    stack.append(child)
                } else {
                    addFile(child)
                }
            }
        }

        var items: [Item] = []
        while let item = largest.popLargest() { items.append(item) }
        var difference = totals.reduce(Int64(0)) {
            $1.change == .same || $1.change == .unknown ? $0 : $0 + $1.bytes
        }
        var otherSpace: Int64?
        if folder == .root, metric == .allocated, isIncluded == nil, tree.rootPath == earlier.rootPath,
            let now = tree.otherSpace, let before = earlier.otherSpace
        {
            otherSpace = now - before
            // That's what the disk says. It includes files that only one of the scans was allowed to see.
            difference = now - before + tree[.root].allocated - earlier[.root].allocated
        }
        return Summary(
            totals: totals.filter { $0.files > 0 }, items: items.reversed(), otherSpace: otherSpace,
            difference: difference)
    }
}

extension FileTree {
    /// What's used on a disk, but isn't in any file that was found. Nil if this isn't a whole disk.
    fileprivate var otherSpace: Int64? {
        syntheticNodes.first { self[$0].kind == BuiltInKind.otherSpace.rawValue }.map { self[$0].allocated }
    }
}
