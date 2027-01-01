/// Picks files by their size and by when they were last changed.
public struct FileFilter: Sendable, Hashable {
    public enum Age: Sendable, Hashable {
        /// Changed in the last days.
        case within(days: Int)
        /// Not changed in the last days.
        case before(days: Int)
    }

    /// In bytes. Nil if the size doesn't matter.
    public var minimumSize: Int64?
    /// Nil if the date doesn't matter.
    public var age: Age?

    public init(minimumSize: Int64? = nil, age: Age? = nil) {
        self.minimumSize = minimumSize
        self.age = age
    }

    /// Whether it lets everything through.
    public var isEmpty: Bool { minimumSize == nil && age == nil }

    func includes(_ node: FileTree.Node, _ metric: SizeMetric, at now: UInt32) -> Bool {
        if let minimumSize, node.size(metric) < minimumSize { return false }
        guard let age else { return true }
        // Without a date, nobody knows.
        guard let days = FileAge.days(since: node.modified, at: now) else { return false }
        switch age {
        case .within(let limit): return days < limit
        case .before(let limit): return days >= limit
        }
    }
}

/// Some of a tree's items.
public struct NodeSet: Sendable {
    /// One bit for each item.
    var bits: ContiguousArray<UInt64>

    init(room count: Int) { bits = ContiguousArray(repeating: 0, count: count / 64 + 1) }

    public func contains(_ id: NodeID) -> Bool { id.index / 64 < bits.count && has(id.index) }

    @inline(__always)
    func has(_ index: Int) -> Bool { bits[index / 64] & (1 << UInt64(index % 64)) != 0 }

    @inline(__always)
    mutating func insert(_ index: Int) { bits[index / 64] |= 1 << UInt64(index % 64) }
}

extension FileTree {
    /// Everything that a filter picks. That includes folders if at least half of what's in them is picked.
    ///
    /// Closed packages count as one file, and so does everything in them.
    ///
    /// - Parameter now: The moment from which ages are seen, in seconds since 1970.
    public func items(
        pickedBy filter: FileFilter, metric: SizeMetric, opensPackages: Bool, at now: UInt32
    ) -> NodeSet {
        var result = NodeSet(room: nodes.count)
        var packed = NodeSet(room: nodes.count)
        var picked = ContiguousArray<Int64>(repeating: 0, count: nodes.count)
        nodes.withUnsafeBufferPointer { nodes in
            func isClosed(_ index: Int) -> Bool { !opensPackages && index > 0 && nodes[index].flags.contains(.package) }

            // Everything in the tree, after the folder that it's in. The numbers don't tell: there are also nodes that
            // another scan has replaced, and a disk's outermost folders move when its free space is added.
            var order: ContiguousArray<UInt32> = [0]
            order.reserveCapacity(nodes.count)
            var position = 0
            while position < order.count {
                let folder = Int(order[position])
                let isPacked = packed.has(folder) || isClosed(folder)
                for index in nodes[folder].children where nodes[index].flags.isDisjoint(with: [.removed, .synthetic]) {
                    order.append(UInt32(index))
                    if isPacked { packed.insert(index) }
                }
                position += 1
            }
            // So on the way back, a folder's turn comes when everything in it has been added up.
            for index in order.lazy.reversed().map(Int.init) where !packed.has(index) {
                let node = nodes[index]
                if node.isDirectory, !isClosed(index) {
                    if picked[index] > 0, picked[index] >= node.size(metric) - picked[index] { result.insert(index) }
                } else if filter.includes(node, metric, at: now) {
                    result.insert(index)
                    picked[index] = node.size(metric)
                }
                if index > 0 { picked[Int(node.parent)] += picked[index] }
            }
            if !opensPackages {
                for index in order.lazy.map(Int.init) where packed.has(index) && result.has(Int(nodes[index].parent)) {
                    result.insert(index)
                }
            }
        }
        return result
    }
}
