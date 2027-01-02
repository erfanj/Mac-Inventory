/// Keeps the sizes of files with several names (hard links) right when a tree changes after its scan.
///
/// Such a file counts once: at the name that's inside the fewest folders, or at the one that sorts first if there are
/// several of those. Names in the Trash come last, because emptying it frees nothing as long as there's another name.
/// `HardLinks` does the same at the end of a scan, so an edited tree and a new scan agree. It also says why it's the other
/// way round on disks that can have old Time Machine backups.
extension FileTree {
    struct LinkedFile {
        struct Size {
            var allocated: Int64 = 0
            var logical: Int64 = 0
        }

        /// Nil as long as it isn't known.
        var size: Size?
        /// The name at which the file should count.
        fileprivate var best: (index: Int, depth: Int, isInTrash: Bool)?
    }

    /// The files with several names inside an item, by their number. Those that count there come with their size.
    func linkedFiles(in id: NodeID) -> [UInt64: LinkedFile] {
        var files: [UInt64: LinkedFile] = [:]
        visitFiles(in: id, opensPackages: true) { _, node in
            guard node.flags.contains(.severalNames) else { return }
            if !node.flags.contains(.hardLink) {
                files[node.fileID] = LinkedFile(size: .init(allocated: node.allocated, logical: node.logical))
            } else if files[node.fileID] == nil {
                files[node.fileID] = LinkedFile()
            }
        }
        return files
    }

    /// Makes each of these files count at its best name, and nowhere else.
    ///
    /// - Parameter includesNewLinks: Whether files can have more names now than when they were scanned. Then a name that
    ///   was the only one has to be looked at, too, which takes longer.
    mutating func recount(_ files: [UInt64: LinkedFile], includesNewLinks: Bool = false) {
        guard !files.isEmpty else { return }
        var files = files
        var names: [Int] = []
        visitAllFiles { index, node, depth, around in
            guard
                includesNewLinks || node.flags.contains(.severalNames), let position = files.index(forKey: node.fileID)
            else { return }
            // If the file last counted at a name that's in the Trash now, that name still has its size.
            if files.values[position].size == nil, !node.flags.contains(.hardLink) {
                files.values[position].size = .init(allocated: node.allocated, logical: node.logical)
            }
            if around.contains(.removed) { return }
            names.append(index)
            let isInTrash = around.contains(.trash)
            let isBest = files.values[position].best.map { best in
                if isInTrash != best.isInTrash { return best.isInTrash }
                return depth != best.depth ? depth < best.depth : isSorted(index, before: best.index) != volume.linksFolders
            }
            if isBest ?? true { files.values[position].best = (index, depth, isInTrash) }
        }

        for index in names {
            guard let file = files[nodes[index].fileID], let size = file.size else { continue }
            let counts = file.best?.index == index
            let (old, new) = (nodes[index], counts ? size : .init())
            nodes[index].allocated = new.allocated
            nodes[index].logical = new.logical
            nodes[index].flags.insert(.severalNames)
            if counts { nodes[index].flags.remove(.hardLink) } else { nodes[index].flags.insert(.hardLink) }
            adjustAncestors(
                of: NodeID(index), allocated: new.allocated - old.allocated, logical: new.logical - old.logical, files: 0)
        }
    }

    /// How many names of each file would be in the Trash together with some items. Only includes files inside the items
    /// that have several names, and also counts names that are in the Trash already.
    ///
    /// - Parameter folders: Those that stay, see `foldersThatStay`.
    func namesInTrash(with ids: [NodeID], leavingOut folders: Set<Int> = []) -> [UInt64: Int] {
        var counts: [UInt64: (chosen: Int, moved: Int, found: Int)] = [:]
        for id in ids {
            visitFiles(in: id, opensPackages: true, leavingOut: folders) { _, node in
                if node.flags.contains(.severalNames) { counts[node.fileID] = (0, 0, 0) }
            }
        }
        guard !counts.isEmpty else { return [:] }
        var chosen = NodeSet(room: nodes.count)
        for id in ids { chosen.insert(id.index) }
        visitAllFiles(marking: chosen, leavingOut: folders) { _, node, _, around in
            guard node.flags.contains(.severalNames), let position = counts.index(forKey: node.fileID) else { return }
            if around.contains(.removed) {
                counts.values[position].moved += 1
            } else if around.contains(.trash) {
                counts.values[position].found += 1
            } else if around.contains(.chosen) {
                counts.values[position].chosen += 1
            }
        }
        // After another look into the Trash, what was moved there is in the tree twice: where it was, and where it is now.
        return counts.mapValues { $0.chosen + max($0.moved, $0.found) }
    }

    // MARK: Folders with several names

    /// The folders with several names inside some items, by their number. Only disks with HFS+ have such folders. Everything
    /// inside one of them counts at the same name of it.
    private func linkedFolders(in ids: [NodeID], leavingOut folders: Set<Int> = []) -> [UInt64: [Int]] {
        guard volume.linksFolders else { return [:] }
        var found: [UInt64: [Int]] = [:]
        nodes.withUnsafeBufferPointer { nodes in
            var stack = ids.map(\.index)
            while let index = stack.popLast() {
                let node = nodes[index]
                if !node.isDirectory || node.flags.contains(.removed) || folders.contains(index) { continue }
                if node.flags.contains(.severalNames) { found[node.fileID, default: []].append(index) }
                for child in node.children where nodes[child].isDirectory { stack.append(child) }
            }
        }
        return found
    }

    /// The numbers of those whose contents count outside of a folder.
    func linkedFolders(countedOutside folder: NodeID) -> Set<UInt64> {
        let counted = linkedFolders(in: [.root]).compactMapValues { names in
            names.first { !nodes[$0].flags.contains(.hardLink) }
        }
        return Set(counted.filter { !isInside(NodeID($0.value), folder) }.keys)
    }

    /// The folders inside some items that are still there without these items, because they have another name.
    func foldersThatStay(without ids: [NodeID]) -> Set<Int> {
        if linkedFolders(in: ids).isEmpty { return [] }
        let all = linkedFolders(in: [.root])
        var stay: Set<Int> = []
        // If a folder stays, every name in it stays as well. That can be another name of a folder that seemed to go.
        while true {
            let more = linkedFolders(in: ids, leavingOut: stay).filter { number, names in
                // If the scan has only found one name, the others are outside of it.
                names.count < max(all[number]?.count ?? 0, 2)
            }
            if more.isEmpty { return stay }
            for names in more.values { stay.formUnion(names) }
        }
    }

    // MARK: All files

    /// Calls `body` for every file of the scan, also for those that were moved to the Trash since.
    ///
    /// - Parameters:
    ///   - chosen: These get the flag `chosen`.
    ///   - folders: Folders in which files don't matter.
    ///   - body: `around` has all flags of the file and of every folder around it. Every folder with the name of a Trash
    ///     has the flag `trash`.
    private func visitAllFiles(
        marking chosen: NodeSet? = nil, leavingOut folders: Set<Int> = [],
        _ body: (_ index: Int, _ node: Node, _ depth: Int, _ around: NodeFlags) -> Void
    ) {
        func flags(of index: Int) -> NodeFlags {
            var flags = nodes[index].flags
            if flags.contains(.directory), SpecialFolders.isNameOfTrash(nameBytes(of: index)) { flags.insert(.trash) }
            if chosen?.has(index) == true { flags.insert(.chosen) }
            return flags
        }
        nodes.withUnsafeBufferPointer { nodes in
            var stack = [(folder: 0, depth: 0, around: flags(of: 0))]
            while let (folder, depth, around) = stack.popLast() {
                for index in nodes[folder].children {
                    let node = nodes[index]
                    let around = around.union(flags(of: index))
                    if !node.isDirectory {
                        body(index, node, depth, around)
                    } else if node.childCount > 0, !folders.contains(index) {
                        stack.append((index, depth + 1, around))
                    }
                }
            }
        }
    }

    /// Compares the paths of two files that are inside the same number of folders.
    private func isSorted(_ first: Int, before second: Int) -> Bool {
        var (first, second) = (first, second)
        var end: [UInt8] = []
        while nodes[first].parent != nodes[second].parent {
            (first, second) = (Int(nodes[first].parent), Int(nodes[second].parent))
            end = [UInt8(ascii: "/")]
        }
        return (nameBytes(of: first) + end).lexicographicallyPrecedes(nameBytes(of: second) + end)
    }
}

extension NodeFlags {
    /// One of the items that something is about. Only `visitAllFiles` has this, and never a tree.
    fileprivate static let chosen = NodeFlags(rawValue: 1 << 15)
}
