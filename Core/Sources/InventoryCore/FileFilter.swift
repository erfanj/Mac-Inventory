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

            // Everything comes after the folder that it's in.
            if !opensPackages {
                for index in nodes.indices.dropFirst() {
                    let parent = Int(nodes[index].parent)
                    if packed.has(parent) || isClosed(parent) { packed.insert(index) }
                }
            }
            // So on the way back, a folder's turn comes when everything in it has been added up.
            for index in nodes.indices.reversed() where !packed.has(index) {
                let node = nodes[index]
                guard node.flags.isDisjoint(with: [.removed, .synthetic]) else { continue }
                if node.isDirectory, !isClosed(index) {
                    if picked[index] > 0, picked[index] >= node.size(metric) - picked[index] { result.insert(index) }
                } else if filter.includes(node, metric, at: now) {
                    result.insert(index)
                    picked[index] = node.size(metric)
                }
                if index > 0 { picked[Int(node.parent)] += picked[index] }
            }
            if !opensPackages {
                for index in nodes.indices where packed.has(index) && result.has(Int(nodes[index].parent)) {
                    result.insert(index)
                }
            }
        }
        return result
    }
}
