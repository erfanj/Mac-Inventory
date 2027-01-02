import Testing

@testable import InventoryCore

/// Describes a tree for tests that don't need a real disk.
indirect enum Item {
    case file(String, Int64, logical: Int64? = nil, modified: UInt32 = 1_700_000_000)
    case folder(String, [Item])

    var allocated: Int64 {
        switch self {
        case .file(_, let size, _, _): size
        case .folder(_, let items): items.reduce(0) { $0 + $1.allocated }
        }
    }

    var name: String {
        switch self {
        case .file(let name, _, _, _), .folder(let name, _): name
        }
    }
}

extension FileTree {
    /// Builds a tree the way a scan would: children together and largest first.
    init(root: String = "/scan", _ items: [Item]) {
        let registry = KindRegistry()
        var lookup = KindLookup(registry: registry)
        var nodes: ContiguousArray<Node> = []
        var names: ContiguousArray<UInt8> = []

        func append(_ name: String, parent: Int) -> Int {
            var node = Node()
            node.parent = UInt32(parent)
            node.nameOffset = UInt32(names.count)
            let bytes = Array(name.utf8)
            node.nameLength = UInt16(bytes.count)
            names.append(contentsOf: bytes)
            node.kind = BuiltInKind.plain.rawValue
            bytes.withUnsafeBufferPointer {
                if let key = ExtensionKey(filename: $0) { node.kind = lookup.number(for: key) }
            }
            node.tint = node.kind
            node.fileID = UInt64(nodes.count + 1)
            nodes.append(node)
            return nodes.count - 1
        }

        // The folders that are still empty. If this used calls inside calls instead, there wouldn't be room for a few hundred
        // folders inside each other: on a Mac, the threads that run the tests only have 512 KB for that.
        var folders = [(append(root.split(separator: "/").last.map(String.init) ?? "/", parent: 0), items)]
        while let (index, items) = folders.popLast() {
            nodes[index].flags.insert(.directory)
            let isPackage = registry.makeKinds()[Int(nodes[index].kind)].isPackage
            if isPackage { nodes[index].flags.insert(.package) } else { nodes[index].kind = BuiltInKind.folder.rawValue }
            let sorted = items.sorted { ($0.allocated, $1.name) > ($1.allocated, $0.name) }
            let children = sorted.map { append($0.name, parent: index) }
            nodes[index].firstChild = UInt32(children.first ?? 0)
            nodes[index].childCount = UInt32(children.count)
            for (child, item) in zip(children, sorted).reversed() {
                switch item {
                case .file(_, let size, let logical, let modified):
                    nodes[child].allocated = size
                    nodes[child].logical = logical ?? size
                    nodes[child].fileCount = 1
                    nodes[child].modified = modified
                case .folder(_, let items):
                    folders.append((child, items))
                }
            }
        }
        // What's inside a folder comes after it.
        for index in nodes.indices.reversed() {
            let node = nodes[index]
            if node.childCount > 0, !node.flags.contains(.package) {
                nodes[index].tint = nodes[Int(node.firstChild)].tint
            }
            guard index > 0 else { break }
            let parent = Int(node.parent)
            nodes[parent].allocated += node.allocated
            nodes[parent].logical += node.logical
            nodes[parent].fileCount += node.fileCount
            nodes[parent].modified = max(nodes[parent].modified, node.modified)
        }
        self.init(nodes: nodes, names: names, kinds: registry.makeKinds(), rootPath: root)
    }

    /// A tree with files of very different sizes, several levels deep.
    static func random(seed: UInt64, items: Int = 2_000) -> FileTree {
        var generator = SeededGenerator(seed: seed)
        let extensions = ["mov", "jpg", "mp3", "pdf", "app", "zip", "swift", "db", "xyzzy", ""]
        var remaining = items
        func contents(depth: Int) -> [Item] {
            (0..<Int.random(in: 1...30, using: &generator)).compactMap { number in
                guard remaining > 0 else { return nil }
                remaining -= 1
                if depth < 7, Int.random(in: 0..<4, using: &generator) == 0 {
                    return .folder("folder \(number)", contents(depth: depth + 1))
                }
                let suffix = extensions.randomElement(using: &generator)!
                let magnitude = Double.random(in: 0...9, using: &generator)
                let size = Int64.random(in: 0..<10, using: &generator) == 0 ? 0 : Int64(exp10(magnitude))
                // Up to ten years old, seen from `randomNow`. Takes its date from the size, so that other tests stay as
                // they are.
                let age = UInt32(truncatingIfNeeded: size &* 7_919) % (10 * 365 * 24 * 60 * 60)
                return .file(
                    "file \(number)" + (suffix.isEmpty ? "" : ".\(suffix)"), size, logical: size / 2 + 7,
                    modified: size % 17 == 3 ? 0 : randomNow - age)
            }
        }
        var all: [Item] = []
        while remaining > 0 { all.append(.folder("top \(all.count)", contents(depth: 0))) }
        return FileTree(all)
    }

    /// The moment when a random tree was scanned.
    static let randomNow: UInt32 = 1_800_000_000

    private static func exp10(_ value: Double) -> Double {
        var result = 1.0
        for _ in 0..<Int(value) { result *= 10 }
        return result * (1 + 9 * (value - value.rounded(.down)))
    }

    var allIDs: [NodeID] {
        var result: [NodeID] = []
        var stack = [NodeID.root]
        while let next = stack.popLast() {
            result.append(next)
            stack.append(contentsOf: children(of: next))
        }
        return result
    }

    /// Everything about a tree except for its internal numbering.
    var summary: [String] {
        allIDs.map { id in
            let node = self[id]
            return "\(path(of: id)) \(node.allocated) \(node.logical) \(node.fileCount) \(node.modified)"
                + " \(kind(of: id).name) \(node.flags.rawValue)"
        }
    }

    mutating func remove(_ id: NodeID) -> Bool { !remove([id]).isEmpty }

    mutating func restore(_ id: NodeID) { restore([id]) }

    mutating func removeExistingItem(_ id: NodeID, sourceLocation: SourceLocation = #_sourceLocation) {
        let isRemoved = remove(id)
        #expect(isRemoved, sourceLocation: sourceLocation)
    }

    func id(_ relative: String) throws -> NodeID { try #require(node(atPath: rootPath + "/" + relative)) }

    /// Checks everything the rest of the code takes for granted about a tree. Edits can change sizes without
    /// changing the order, so that is only checked on request.
    func checkInvariants(sorted: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) {
        for id in allIDs {
            let node = self[id]
            let children = children(of: id)
            #expect(node.allocated >= 0 && node.logical >= 0, sourceLocation: sourceLocation)
            for child in children { #expect(parent(of: child) == id, sourceLocation: sourceLocation) }
            guard node.isDirectory, !node.flags.contains(.mountPoint) else { continue }
            let real = children.filter { !self[$0].flags.contains(.synthetic) }
            #expect(node.allocated == real.reduce(0) { $0 + self[$1].allocated }, sourceLocation: sourceLocation)
            #expect(node.logical == real.reduce(0) { $0 + self[$1].logical }, sourceLocation: sourceLocation)
            #expect(node.fileCount == real.reduce(0) { $0 + self[$1].fileCount }, sourceLocation: sourceLocation)
            if sorted {
                #expect(zip(real, real.dropFirst()).allSatisfy { self[$0].allocated >= self[$1].allocated },
                    sourceLocation: sourceLocation)
            }
        }
    }
}
