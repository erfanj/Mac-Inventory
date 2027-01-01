extension FileTree {
    /// Takes items out of the tree and subtracts their size from every folder around them. Returns those for which that
    /// was possible. None of them may be inside another.
    ///
    /// Files that also have a name somewhere else stay on the disk, and count there from now on.
    public mutating func remove(_ ids: [NodeID]) -> [NodeID] {
        var removed: [NodeID] = []
        var linked: [UInt64: LinkedFile] = [:]
        for id in ids {
            let node = nodes[id.index]
            guard id != .root, node.flags.isDisjoint(with: [.removed, .synthetic]) else { continue }
            adjustAncestors(of: id, allocated: -node.allocated, logical: -node.logical, files: -Int64(node.fileCount))
            nodes[id.index].flags.insert(.removed)
            linked.merge(linkedFiles(in: id).filter { $0.value.size != nil }) { first, _ in first }
            removed.append(id)
        }
        recount(linked)
        return removed
    }

    /// Puts removed items back.
    public mutating func restore(_ ids: [NodeID]) {
        var linked: [UInt64: LinkedFile] = [:]
        for id in ids {
            let node = nodes[id.index]
            guard node.flags.contains(.removed) else { continue }
            nodes[id.index].flags.remove(.removed)
            adjustAncestors(of: id, allocated: node.allocated, logical: node.logical, files: Int64(node.fileCount))
            linked.merge(linkedFiles(in: id)) { first, second in first.size == nil ? second : first }
        }
        recount(linked)
    }

    /// Replaces the contents of a folder with those from a newer scan of the same folder.
    ///
    /// Items outside the folder keep their identifiers. Items inside get new ones.
    public mutating func replaceContents(of id: NodeID, with fresh: FileTree) {
        let old = nodes[id.index]
        let new = fresh.nodes[0]
        let nodeShift = UInt32(nodes.count - 1)  // The fresh root isn't copied, so its children move down by one.
        let nameShift = UInt32(names.count)
        let kindMap = adopt(fresh.kinds)
        let linkedBefore = linkedFiles(in: id)
        leftovers += nodeCount(inside: id)

        names.append(contentsOf: fresh.names)
        nodes.reserveCapacity(nodes.count + fresh.nodes.count)
        for index in fresh.nodes.indices.dropFirst() {
            var node = fresh.nodes[index]
            node.parent = node.parent == 0 ? UInt32(id.index) : node.parent + nodeShift
            if node.childCount > 0 { node.firstChild += nodeShift }
            node.nameOffset += nameShift
            node.kind = kindMap[Int(node.kind)]
            node.tint = kindMap[Int(node.tint)]
            nodes.append(node)
        }

        nodes[id.index].firstChild = new.childCount > 0 ? new.firstChild + nodeShift : 0
        nodes[id.index].childCount = new.childCount
        nodes[id.index].allocated = new.allocated
        nodes[id.index].logical = new.logical
        nodes[id.index].fileCount = new.fileCount
        nodes[id.index].modified = new.modified
        nodes[id.index].fileID = new.fileID
        if !old.flags.contains(.package) { nodes[id.index].tint = kindMap[Int(new.tint)] }
        nodes[id.index].flags.subtract([.unreadable, .leftOut])
        nodes[id.index].flags.formUnion(new.flags.intersection(.unreadable))
        adjustAncestors(
            of: id, allocated: new.allocated - old.allocated, logical: new.logical - old.logical,
            files: Int64(new.fileCount) - Int64(old.fileCount))
        // The new scan doesn't know about names outside the folder.
        recount(linkedBefore.merging(linkedFiles(in: id)) { _, now in now }, includesNewLinks: true)
    }

    /// Whether it's about time to call `tidied`. Otherwise, scanning the same folder over and over would take up more and
    /// more memory.
    public var hasManyLeftovers: Bool { leftovers > max(nodes.count / 2, 100_000) }

    /// The same tree without anything that other scans have replaced or that's in the Trash. Everything in it gets a new
    /// identifier.
    public func tidied() -> FileTree {
        var (nodes, names) = (ContiguousArray<Node>(), ContiguousArray<UInt8>())
        nodes.reserveCapacity(self.nodes.count - leftovers)

        func add(_ index: Int, to folder: Int) {
            var node = self.nodes[index]
            node.parent = UInt32(folder)
            node.nameOffset = UInt32(names.count)
            names.append(contentsOf: nameBytes(of: index))
            nodes.append(node)
        }

        add(0, to: 0)
        // The same order as after a scan: what's inside a folder is close together.
        var folders = [0]
        while let folder = folders.popLast() {
            let first = nodes.count
            for child in nodes[folder].children where !self.nodes[child].flags.contains(.removed) { add(child, to: folder) }
            nodes[folder].firstChild = UInt32(first)
            nodes[folder].childCount = UInt32(nodes.count - first)
            folders += (first..<nodes.count).reversed().filter { nodes[$0].childCount > 0 }
        }

        var tree = self
        (tree.nodes, tree.names, tree.leftovers) = (nodes, names, 0)
        return tree
    }

    private func nodeCount(inside id: NodeID) -> Int {
        var (count, folders) = (0, [id.index])
        while let folder = folders.popLast() {
            count += nodes[folder].children.count
            folders += nodes[folder].children.filter { nodes[$0].childCount > 0 }
        }
        return count
    }

    /// Adds entries for the parts of a volume that no scanned file accounts for.
    ///
    /// Whatever is used but wasn't found belongs to other volumes on the same disk, to snapshots, or to folders that
    /// can't be read.
    public mutating func setSpace(_ space: Volume.Space) {
        setVolumeSpace(free: space.free, other: space.capacity - space.free - nodes[0].allocated)
    }

    /// The entries sit beside the volume's top-level folders but don't count towards its size.
    mutating func setVolumeSpace(free: Int64, other: Int64) {
        let entries: [(BuiltInKind, Int64)] = [(.otherSpace, other), (.freeSpace, free)]
        let existing = syntheticNodes
        if existing.count == entries.count {
            for (id, entry) in zip(existing.reversed(), entries) {
                let size = min(max(0, entry.1), SizeLimit.disk)
                // Writing the same number again would copy the whole tree if something else still uses it.
                if nodes[id.index].allocated == size { continue }
                nodes[id.index].allocated = size
                nodes[id.index].logical = size
            }
            return
        }

        // Children must stay contiguous, so the root's children move to the end where there is room to add two.
        let children = nodes[0].children
        let start = nodes.count
        for index in children { nodes.append(nodes[index]) }
        for (offset, index) in children.enumerated() {
            for child in nodes[index].children { nodes[child].parent = UInt32(start + offset) }
        }
        for (kind, bytes) in entries {
            var node = Node()
            node.allocated = min(max(0, bytes), SizeLimit.disk)
            node.logical = node.allocated
            node.kind = kind.rawValue
            node.tint = kind.rawValue
            node.flags = .synthetic
            node.nameOffset = UInt32(names.count)
            let name = Array(kind.kind.name.utf8)
            node.nameLength = UInt16(name.count)
            names.append(contentsOf: name)
            nodes.append(node)
        }
        nodes[0].firstChild = UInt32(start)
        nodes[0].childCount = UInt32(nodes.count - start)
    }

    /// Passes a change on to the folders around an item. What's in the Trash doesn't count in the folders around it any more,
    /// so if one of them is there, this ends with it.
    mutating func adjustAncestors(of id: NodeID, allocated: Int64, logical: Int64, files: Int64) {
        guard allocated != 0 || logical != 0 || files != 0 else { return }
        var index = id.index
        while index != 0, !nodes[index].flags.contains(.removed) {
            index = Int(nodes[index].parent)
            nodes[index].allocated = min(max(0, nodes[index].allocated + allocated), SizeLimit.total)
            nodes[index].logical = min(max(0, nodes[index].logical + logical), SizeLimit.total)
            nodes[index].fileCount = UInt32(clamping: Int64(nodes[index].fileCount) + files)
        }
    }

    /// Merges another tree's kinds into this one and returns how its numbers translate.
    private mutating func adopt(_ other: [FileKind]) -> [UInt16] {
        var numbers: [String: UInt16] = [:]
        for kind in kinds where !kind.fileExtension.isEmpty { numbers[kind.fileExtension] = kind.id }
        return other.map { kind in
            if kind.fileExtension.isEmpty { return kind.id }
            if let number = numbers[kind.fileExtension] { return number }
            guard kinds.count < Int(UInt16.max) else { return BuiltInKind.plain.rawValue }
            let number = UInt16(kinds.count)
            kinds.append(
                FileKind(
                    id: number, fileExtension: kind.fileExtension, name: kind.name, category: kind.category,
                    isPackage: kind.isPackage))
            numbers[kind.fileExtension] = number
            return number
        }
    }
}
