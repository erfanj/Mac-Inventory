import Dispatch
import Foundation

/// How much space one kind of file uses.
public struct KindUsage: Sendable, Identifiable, Hashable {
    public let kind: FileKind
    public let bytes: Int64
    public let files: Int

    public var id: UInt16 { kind.id }
}

/// How much space one category uses, broken down by kind.
public struct CategoryUsage: Sendable, Identifiable, Hashable {
    public let category: FileCategory
    public let bytes: Int64
    public let files: Int
    /// Largest first.
    public let kinds: [KindUsage]

    public var id: FileCategory { category }
}

/// The items whose name contains some text.
public struct SearchMatches: Sendable {
    fileprivate var bits: ContiguousArray<UInt64>
    /// Matching items, not counting what's inside a matching folder. Largest first, at most as many as asked for.
    public fileprivate(set) var items: [NodeID] = []
    /// Number of matching items, including any left out of `items`.
    public fileprivate(set) var count = 0
    /// Total size of the matching items.
    public fileprivate(set) var bytes: Int64 = 0

    /// Whether an item matches, is inside a match, or is a folder with a match inside.
    public func touches(_ id: NodeID) -> Bool {
        let word = id.index / 64
        return word < bits.count && bits[word] & (1 << UInt64(id.index % 64)) != 0
    }

    fileprivate mutating func insert(_ index: Int) { bits[index / 64] |= 1 << UInt64(index % 64) }
    fileprivate func has(_ index: Int) -> Bool { bits[index / 64] & (1 << UInt64(index % 64)) != 0 }
}

extension FileTree {
    /// Calls `body` for every file inside a folder. Closed packages count as one file.
    func visitFiles(in id: NodeID, opensPackages: Bool, _ body: (Int, Node) -> Void) {
        nodes.withUnsafeBufferPointer { nodes in
            guard isExpandable(id, opensPackages: opensPackages) else {
                if !nodes[id.index].isDirectory || nodes[id.index].flags.contains(.package) { body(id.index, nodes[id.index]) }
                return
            }
            var stack = [id.index]
            while let folder = stack.popLast() {
                for index in nodes[folder].children {
                    let node = nodes[index]
                    if !node.flags.isDisjoint(with: [.removed, .synthetic]) { continue }
                    if node.isDirectory, opensPackages || !node.flags.contains(.package) {
                        if node.childCount > 0 { stack.append(index) }
                    } else {
                        body(index, node)
                    }
                }
            }
        }
    }

    /// The number of folders that belong to the scan, including the scanned one.
    public var folderCount: Int {
        var (count, stack) = (1, [0])
        while let folder = stack.popLast() {
            for index in nodes[folder].children
            where nodes[index].isDirectory && nodes[index].flags.isDisjoint(with: [.removed, .mountPoint]) {
                count += 1
                if nodes[index].childCount > 0 { stack.append(index) }
            }
        }
        return count
    }

    /// Breaks a folder's contents down by category and kind, largest first.
    public func usage(in id: NodeID, metric: SizeMetric, opensPackages: Bool) -> [CategoryUsage] {
        var bytes = [Int64](repeating: 0, count: kinds.count)
        var files = [Int](repeating: 0, count: kinds.count)
        visitFiles(in: id, opensPackages: opensPackages) { _, node in
            bytes[Int(node.kind)] += node.size(metric)
            files[Int(node.kind)] += 1
        }
        let used = kinds.indices.filter { files[$0] > 0 }.map {
            KindUsage(kind: kinds[$0], bytes: bytes[$0], files: files[$0])
        }
        return Dictionary(grouping: used, by: \.kind.category).map { category, kinds in
            CategoryUsage(
                category: category, bytes: kinds.reduce(0) { $0 + $1.bytes }, files: kinds.reduce(0) { $0 + $1.files },
                kinds: kinds.sorted { ($0.bytes, $0.files, $1.kind.id) > ($1.bytes, $1.files, $0.kind.id) })
        }
        .sorted { ($0.bytes, $1.category.rawValue) > ($1.bytes, $0.category.rawValue) }
    }

    /// The largest files inside a folder, largest first.
    public func largestFiles(
        in id: NodeID, limit: Int, metric: SizeMetric, opensPackages: Bool,
        where isIncluded: (FileKind) -> Bool = { _ in true }
    ) -> [NodeID] {
        let included = kinds.map(isIncluded)
        // Keeps the best candidates with the smallest on top, ready to be replaced.
        var best = Heap<Int>()
        visitFiles(in: id, opensPackages: opensPackages) { index, node in
            let size = node.size(metric)
            guard size > 0, included[Int(node.kind)] else { return }
            if best.count >= limit {
                guard let smallest = best.topPriority, size > -smallest else { return }
                _ = best.popLargest()
            }
            best.insert(index, priority: -size)
        }
        var result: [NodeID] = []
        while let index = best.popLargest() { result.append(NodeID(index)) }
        return result.reversed()
    }

    /// Finds items by name. Case doesn't matter.
    public func search(for text: String, in id: NodeID, limit: Int, metric: SizeMetric) -> SearchMatches {
        var result = SearchMatches(bits: ContiguousArray(repeating: 0, count: nodes.count / 64 + 1))
        guard !text.isEmpty else { return result }
        // Names are compared as bytes, ignoring case for A to Z only. Other letters need a pattern for each way
        // they're likely to be written, and accented ones can also be stored in two ways.
        let patterns = Set(
            [text, text.lowercased(), text.uppercased(), text.capitalized].flatMap {
                [$0.precomposedStringWithCanonicalMapping, $0.decomposedStringWithCanonicalMapping]
            }
            .map { $0.utf8.map(Self.lowercased) })

        // Compare all names first, on all cores. Each block covers whole words of the bit set, so blocks
        // never write to the same memory.
        let blockSize = 64 * 1024
        let blocks = (nodes.count + blockSize - 1) / blockSize
        nodes.withUnsafeBufferPointer { nodes in
            names.withUnsafeBufferPointer { names in
                result.bits.withUnsafeMutableBufferPointer { bits in
                    nonisolated(unsafe) let (nodes, names, bits) = (nodes, names, bits)
                    DispatchQueue.concurrentPerform(iterations: blocks) { block in
                        for index in block * blockSize..<min((block + 1) * blockSize, nodes.count) {
                            let start = Int(nodes[index].nameOffset)
                            let name = UnsafeBufferPointer(rebasing: names[start..<start + Int(nodes[index].nameLength)])
                            if patterns.contains(where: { Self.contains(name, $0) }) {
                                bits[index / 64] |= 1 << UInt64(index % 64)
                            }
                        }
                    }
                }
            }
        }

        // Then walk the folder: everything inside a match is highlighted with it, and so is the way to it.
        let named = result
        result.bits = ContiguousArray(repeating: 0, count: named.bits.count)
        var best = Heap<Int>()
        var stack: [(index: Int, isInsideMatch: Bool)] = [(id.index, false)]
        while let (folder, isInsideMatch) = stack.popLast() {
            for index in nodes[folder].children {
                let node = nodes[index]
                if !node.flags.isDisjoint(with: [.removed, .synthetic]) { continue }
                let isMatch = named.has(index)
                if isMatch || isInsideMatch { result.insert(index) }
                if isMatch && !isInsideMatch {
                    result.count += 1
                    result.bytes += node.size(metric)
                    best.insert(index, priority: -node.size(metric))
                    if best.count > limit { _ = best.popLargest() }
                    var parent = folder
                    while !result.has(parent) {
                        result.insert(parent)
                        parent = Int(nodes[parent].parent)
                    }
                }
                if node.childCount > 0 { stack.append((index, isMatch || isInsideMatch)) }
            }
        }
        while let index = best.popLargest() { result.items.append(NodeID(index)) }
        result.items.reverse()
        return result
    }

    @inline(__always)
    private static func lowercased(_ byte: UInt8) -> UInt8 {
        byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z") ? byte | 0x20 : byte
    }

    @inline(__always)
    private static func contains(_ name: UnsafeBufferPointer<UInt8>, _ pattern: [UInt8]) -> Bool {
        guard name.count >= pattern.count else { return false }
        for start in 0...(name.count - pattern.count) where lowercased(name[start]) == pattern[0] {
            var offset = 1
            while offset < pattern.count, lowercased(name[start + offset]) == pattern[offset] { offset += 1 }
            if offset == pattern.count { return true }
        }
        return false
    }
}
