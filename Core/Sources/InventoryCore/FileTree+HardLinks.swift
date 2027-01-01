/// Keeps the sizes of files with several names (hard links) right when a tree changes after its scan.
///
/// Such a file counts once: at the name that's inside the fewest folders, or at the one that sorts first if there are
/// several of those. `HardLinks` does the same at the end of a scan, so an edited tree and a new scan agree.
extension FileTree {
    struct LinkedFile {
        struct Size {
            var allocated: Int64 = 0
            var logical: Int64 = 0
        }

        /// Nil as long as it isn't known.
        var size: Size?
        /// The name at which the file should count.
        fileprivate var best: (index: Int, depth: Int)?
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
        visitAllFiles { index, node, depth, isInTrash in
            guard
                includesNewLinks || node.flags.contains(.severalNames), let position = files.index(forKey: node.fileID)
            else { return }
            // If the file last counted at a name that's in the Trash now, that name still has its size.
            if files.values[position].size == nil, !node.flags.contains(.hardLink) {
                files.values[position].size = .init(allocated: node.allocated, logical: node.logical)
            }
            if isInTrash { return }
            names.append(index)
            let isBest = files.values[position].best.map { best in
                depth != best.depth ? depth < best.depth : isSorted(index, before: best.index)
            }
            if isBest ?? true { files.values[position].best = (index, depth) }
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
    /// that have several names, and also counts names that were moved to the Trash before.
    func namesInTrash(with ids: [NodeID]) -> [UInt64: Int] {
        var counts: [UInt64: Int] = [:]
        for id in ids {
            visitFiles(in: id, opensPackages: true) { _, node in
                if node.flags.contains(.severalNames) { counts[node.fileID, default: 0] += 1 }
            }
        }
        guard !counts.isEmpty else { return [:] }
        visitAllFiles { _, node, _, isInTrash in
            guard isInTrash, node.flags.contains(.severalNames), let position = counts.index(forKey: node.fileID) else {
                return
            }
            counts.values[position] += 1
        }
        return counts
    }

    /// Calls `body` for every file of the scan, also for those that were moved to the Trash since.
    private func visitAllFiles(_ body: (_ index: Int, _ node: Node, _ depth: Int, _ isInTrash: Bool) -> Void) {
        nodes.withUnsafeBufferPointer { nodes in
            var stack = [(folder: 0, depth: 0, isInTrash: false)]
            while let (folder, depth, isInTrash) = stack.popLast() {
                for index in nodes[folder].children {
                    let node = nodes[index]
                    let isInTrash = isInTrash || node.flags.contains(.removed)
                    if !node.isDirectory {
                        body(index, node, depth, isInTrash)
                    } else if node.childCount > 0 {
                        stack.append((index, depth + 1, isInTrash))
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
