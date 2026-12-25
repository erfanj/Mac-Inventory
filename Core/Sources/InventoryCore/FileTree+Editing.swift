extension FileTree {
    /// What it takes to undo a removal.
    public struct Removal: Sendable {
        public let id: NodeID
        fileprivate let node: Node
    }

    /// Takes an item out of the tree and subtracts its size from every folder around it.
    public mutating func remove(_ id: NodeID) -> Removal? {
        let node = nodes[id.index]
        guard id != .root, !node.flags.contains(.removed), !node.flags.contains(.synthetic) else { return nil }
        adjustAncestors(of: id, allocated: -node.allocated, logical: -node.logical, files: -Int64(node.fileCount))
        nodes[id.index].flags.insert(.removed)
        nodes[id.index].allocated = 0
        nodes[id.index].logical = 0
        nodes[id.index].fileCount = 0
        return Removal(id: id, node: node)
    }

    /// Puts a removed item back.
    public mutating func restore(_ removal: Removal) {
        guard nodes[removal.id.index].flags.contains(.removed) else { return }
        let node = removal.node
        nodes[removal.id.index] = node
        adjustAncestors(of: removal.id, allocated: node.allocated, logical: node.logical, files: Int64(node.fileCount))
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
        if !old.flags.contains(.package) { nodes[id.index].tint = kindMap[Int(new.tint)] }
        nodes[id.index].flags.remove(.unreadable)
        nodes[id.index].flags.formUnion(new.flags.intersection(.unreadable))
        adjustAncestors(
            of: id, allocated: new.allocated - old.allocated, logical: new.logical - old.logical,
            files: Int64(new.fileCount) - Int64(old.fileCount))
    }

    /// Adds entries for the parts of a volume that no scanned file accounts for.
    ///
    /// They sit beside the volume's top-level folders but don't count towards its size.
    public mutating func setVolumeSpace(free: Int64, other: Int64) {
        let entries: [(BuiltInKind, Int64)] = [(.otherSpace, other), (.freeSpace, free)]
        let existing = syntheticNodes
        if existing.count == entries.count {
            for (id, entry) in zip(existing.reversed(), entries) {
                nodes[id.index].allocated = max(0, entry.1)
                nodes[id.index].logical = max(0, entry.1)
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
            node.allocated = max(0, bytes)
            node.logical = max(0, bytes)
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

    private mutating func adjustAncestors(of id: NodeID, allocated: Int64, logical: Int64, files: Int64) {
        var index = id.index
        while index != 0 {
            index = Int(nodes[index].parent)
            nodes[index].allocated += allocated
            nodes[index].logical += logical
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
