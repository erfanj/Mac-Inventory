import Foundation

/// Turns the live tree into a compact `FileTree`.
struct TreeBuilder {
    let live: LiveTree
    let registry: KindRegistry
    let volume: ScannedVolume

    /// A folder whose children are waiting to be copied.
    private struct Pending {
        var directory: Int
        var node: Int
    }

    // MARK: Finished scan

    func build() -> (FileTree, [ScanIssue]) {
        let kinds = registry.makeKinds()
        var nodes = ContiguousArray<FileTree.Node>()
        nodes.reserveCapacity(live.entries.count)
        nodes.append(makeNode(entry: 0, parent: 0, kinds: kinds))

        // Going depth first keeps everything inside a folder close together in memory.
        var stack = [Pending(directory: 0, node: 0)]
        var order: [(size: Int64, entry: Int)] = []
        var issues: [ScanIssue] = []
        while let folder = stack.popLast() {
            let failure = live.directories.base[folder.directory].failure.load(ordering: .relaxed)
            if failure != 0 {
                nodes[folder.node].flags.insert(.unreadable)
                let path = live.pathBytes(ofDirectory: folder.directory)
                issues.append(ScanIssue(path: String(decoding: path, as: UTF8.self), errorNumber: failure))
            }

            order.removeAll(keepingCapacity: true)
            for entry in live.directories.base[folder.directory].childRange { order.append((size(ofEntry: entry), entry)) }
            sortBySizeThenName(&order)

            let first = nodes.count
            nodes[folder.node].firstChild = UInt32(first)
            nodes[folder.node].childCount = UInt32(order.count)
            for item in order { nodes.append(makeNode(entry: item.entry, parent: folder.node, kinds: kinds)) }
            for offset in order.indices.reversed() {
                let directory = live.entries.base[order[offset].entry].directory
                if directory != LiveTree.none { stack.append(Pending(directory: Int(directory), node: first + offset)) }
            }
        }

        // Children always come after their folder, so going backwards sees every child before its folder.
        nodes.withUnsafeMutableBufferPointer { nodes in
            for index in nodes.indices.dropFirst().reversed() {
                let parent = Int(nodes[index].parent)
                nodes[parent].modified = max(nodes[parent].modified, nodes[index].modified)
            }
        }
        Self.tintFolders(&nodes)

        let names = ContiguousArray(UnsafeBufferPointer(start: live.names.base, count: live.names.count))
        issues.sort { $0.path < $1.path }
        var tree = FileTree(nodes: nodes, names: names, kinds: kinds, rootPath: live.rootPath, volume: volume)
        tree.markSpecialFolders(home: DiskScanner.canonicalPath(NSHomeDirectory()))
        return (tree, issues)
    }

    // MARK: Scan in progress

    /// Copies the largest items found so far, opening the largest folders first until there are `limit` items.
    func preview(limit: Int) -> FileTree {
        // Items can turn up with kinds that were registered after this point. They're shown as plain for now.
        let kinds = registry.makeKinds()
        var nodes = ContiguousArray<FileTree.Node>()
        var names = ContiguousArray<UInt8>()

        func append(entry: Int, parent: Int) {
            var node = makeNode(entry: entry, parent: parent, kinds: kinds)
            node.nameOffset = UInt32(names.count)
            names.append(contentsOf: live.name(ofEntry: entry))
            nodes.append(node)
        }

        append(entry: 0, parent: 0)
        var queue = Heap<Pending>()
        queue.insert(Pending(directory: 0, node: 0), priority: .max)
        let childLimit = max(200, limit / 40)
        var order: [(size: Int64, entry: Int)] = []
        while nodes.count < limit, let folder = queue.popLargest() {
            order.removeAll(keepingCapacity: true)
            for entry in live.directories.base[folder.directory].childRange {
                let size = size(ofEntry: entry)
                if size > 0 { order.append((size, entry)) }
            }
            order.sort { $0.size != $1.size ? $0.size > $1.size : $0.entry < $1.entry }

            let first = nodes.count
            for item in order.prefix(childLimit) {
                let directory = live.entries.base[item.entry].directory
                if directory != LiveTree.none {
                    queue.insert(Pending(directory: Int(directory), node: nodes.count), priority: item.size)
                }
                append(entry: item.entry, parent: folder.node)
            }
            nodes[folder.node].firstChild = UInt32(first)
            nodes[folder.node].childCount = UInt32(nodes.count - first)
        }
        Self.tintFolders(&nodes)
        return FileTree(nodes: nodes, names: names, kinds: kinds, rootPath: live.rootPath, volume: volume)
    }

    // MARK: Shared

    private func size(ofEntry index: Int) -> Int64 {
        let directory = live.entries.base[index].directory
        if directory == LiveTree.none { return live.entries.base[index].allocated }
        return live.directories.base[Int(directory)].allocated.load(ordering: .relaxed)
    }

    private func makeNode(entry index: Int, parent: Int, kinds: [FileKind]) -> FileTree.Node {
        let entry = live.entries.base[index]
        var node = FileTree.Node()
        node.fileID = entry.fileID
        node.parent = UInt32(parent)
        node.nameOffset = entry.nameOffset
        node.nameLength = entry.nameLength
        node.modified = entry.modified
        node.flags = entry.flags
        let kind = Int(entry.kind) < kinds.count ? entry.kind : BuiltInKind.plain.rawValue
        node.kind = kind
        node.tint = kind
        if entry.flags.contains(.directory) {
            node.modified = 0
            if kinds[Int(kind)].isPackage {
                node.flags.insert(.package)
            } else {
                // A folder's extension means nothing unless it's a package: "v1.app" is, "data.js" isn't.
                node.kind = BuiltInKind.folder.rawValue
                node.tint = BuiltInKind.folder.rawValue
            }
        }
        if entry.directory == LiveTree.none {
            node.allocated = entry.allocated
            node.logical = entry.logical
            node.fileCount = entry.flags.contains(.directory) ? 0 : 1
        } else {
            let base = live.directories.base + Int(entry.directory)
            node.allocated = base.pointee.allocated.load(ordering: .relaxed)
            node.logical = base.pointee.logical.load(ordering: .relaxed)
            node.fileCount = UInt32(clamping: base.pointee.files.load(ordering: .relaxed))
        }
        return node
    }

    /// Gives folders the colour of their largest file. Packages keep their own.
    static func tintFolders(_ nodes: inout ContiguousArray<FileTree.Node>) {
        nodes.withUnsafeMutableBufferPointer { nodes in
            for index in nodes.indices.reversed()
            where nodes[index].childCount > 0 && !nodes[index].flags.contains(.package) {
                nodes[index].tint = nodes[Int(nodes[index].firstChild)].tint
            }
        }
    }

    private func sortBySizeThenName(_ items: inout [(size: Int64, entry: Int)]) {
        guard items.count > 1 else { return }
        items.sort { a, b in
            if a.size != b.size { return a.size > b.size }
            return live.name(ofEntry: a.entry).lexicographicallyPrecedes(live.name(ofEntry: b.entry))
        }
    }
}
