/// How to get from one treemap to another by moving tiles instead of swapping the picture.
///
/// Tiles are matched by path, so this works between any two layouts: after zooming in or out, after deleting
/// something, and between two snapshots of a scan in progress. Tiles without a counterpart move along with the
/// folder around them while they fade in or out.
public struct TreemapTransition: Sendable {
    public enum Change: UInt8, Sendable {
        /// Shown before and after.
        case moves
        /// Only shown after. `cell` refers to the new layout.
        case appears
        /// Only shown before. `cell` refers to the old layout.
        case leaves
    }

    public struct Tile: Sendable {
        public var from: TreemapRect
        public var to: TreemapRect
        public var fromSlopes: SIMD4<Float>
        public var toSlopes: SIMD4<Float>
        /// Position in the `cells` of the layout it belongs to.
        public var cell: Int
        /// For a tile that moves, its position in the old layout's `cells`.
        public var oldCell: Int?
        public var change: Change
    }

    /// All tiles in the order they have to be drawn, so that the first picture is exactly the old layout and the
    /// last one exactly the new layout.
    public let tiles: ContiguousArray<Tile>
    /// The part of `tiles` that stays, in the same order as the new layout's cells.
    public let staying: Range<Int>

    public init(from old: TreemapLayout, to new: TreemapLayout) {
        let oldCells = Dictionary(zip(old.keys, old.keys.indices), uniquingKeysWith: { first, _ in first })
        let newCells = Dictionary(zip(new.keys, new.keys.indices), uniquingKeysWith: { first, _ in first })

        // How the two displayed folders relate decides the direction things move in. The old one doesn't fill the
        // view if it was still moving.
        let oldBounds =
            old.cells.first?.rect ?? TreemapRect(minX: 0, minY: 0, maxX: Float(old.width), maxY: Float(old.height))
        let newBounds = TreemapRect(minX: 0, minY: 0, maxX: Float(new.width), maxY: Float(new.height))
        var newRootStart = newBounds
        var oldRootEnd = oldBounds
        if let cell = new.pathKeys.reversed().lazy.compactMap({ oldCells[$0] }).first {
            // Zooming in: the new folder, or the smallest visible folder around it, grows to fill the view.
            newRootStart = old.cells[cell].rect
            oldRootEnd = oldBounds.mapped(from: newRootStart, to: newBounds)
        } else if let cell = old.pathKeys.reversed().lazy.compactMap({ newCells[$0] }).first {
            // Zooming out: the old folder shrinks to its place in the new one.
            oldRootEnd = new.cells[cell].rect
            newRootStart = newBounds.mapped(from: oldRootEnd, to: oldBounds)
        }

        func isFolder(_ cell: TreemapCell) -> Bool { cell.role == .folder }

        var arriving = ContiguousArray<Tile>()
        arriving.reserveCapacity(new.cells.count)
        var parents: [Int] = []
        for (index, cell) in new.cells.enumerated() {
            while let last = parents.last, index >= Int(new.cells[last].end) { parents.removeLast() }
            var tile = Tile(
                from: newRootStart, to: cell.rect, fromSlopes: cell.slopes, toSlopes: cell.slopes, cell: index,
                change: .appears)
            if let match = oldCells[new.keys[index]] {
                tile.from = old.cells[match].rect
                tile.fromSlopes = old.cells[match].slopes
                if isFolder(old.cells[match]) == isFolder(cell) {
                    tile.change = .moves
                    tile.oldCell = match
                }
            } else if let parent = parents.last {
                tile.from = cell.rect.mapped(from: arriving[parent].to, to: arriving[parent].from)
            }
            arriving.append(tile)
            if isFolder(cell) { parents.append(index) }
        }

        // What leaves is on top and hides what's about to appear. The exception are folders that things inside
        // may come out of. Those are at the bottom. Inside a folder that stays, everything that goes goes as a
        // whole, and has to be on top of that folder.
        var below = ContiguousArray<Tile>()
        var above = ContiguousArray<Tile>()
        // Every old cell needs its destination, because the ones inside it may depend on that.
        var leaving = ContiguousArray<Tile>()
        leaving.reserveCapacity(old.cells.count)
        parents.removeAll()
        for (index, cell) in old.cells.enumerated() {
            while let last = parents.last, index >= Int(old.cells[last].end) { parents.removeLast() }
            var tile = Tile(
                from: cell.rect, to: oldRootEnd, fromSlopes: cell.slopes, toSlopes: cell.slopes, cell: index,
                change: .leaves)
            if let match = newCells[old.keys[index]] {
                tile.to = new.cells[match].rect
                tile.toSlopes = new.cells[match].slopes
                if isFolder(new.cells[match]) == isFolder(cell) { tile.change = .moves }
            } else if let parent = parents.last {
                tile.to = cell.rect.mapped(from: leaving[parent].from, to: leaving[parent].to)
            }
            leaving.append(tile)
            if tile.change == .leaves {
                if isFolder(cell), !parents.contains(where: { leaving[$0].change == .moves }) {
                    below.append(tile)
                } else {
                    above.append(tile)
                }
            }
            if isFolder(cell) { parents.append(index) }
        }

        tiles = below + arriving + above
        staying = below.count..<below.count + arriving.count
    }
}

extension FileTree {
    /// Identifies cells by a hash of their path, because node numbers differ between scans.
    func treemapKeys(root: NodeID, cells: ContiguousArray<TreemapCell>) -> (path: [UInt64], cells: [UInt64]) {
        func key(_ node: Int, in parent: UInt64) -> UInt64 {
            let start = Int(nodes[node].nameOffset)
            return Self.hash(names[start..<start + Int(nodes[node].nameLength)], seed: parent)
        }

        var path = [Self.hash(rootPath.utf8, seed: 0xCBF2_9CE4_8422_2325)]
        for ancestor in (ancestors(of: root) + [root]).dropFirst() { path.append(key(ancestor.index, in: path.last!)) }

        var keys: [UInt64] = []
        keys.reserveCapacity(cells.count)
        var parents: [Int] = []
        for (index, cell) in cells.enumerated() {
            while let last = parents.last, index >= Int(cells[last].end) { parents.removeLast() }
            if let parent = parents.last {
                // No file can be called "/", so a remainder can't be mistaken for one.
                let isRemainder = cell.role == .remainder
                keys.append(
                    isRemainder ? Self.hash("/".utf8, seed: keys[parent]) : key(cell.node.index, in: keys[parent]))
            } else {
                keys.append(path.last!)
            }
            if cell.role == .folder { parents.append(index) }
        }
        return (path, keys)
    }

    /// FNV-1a, with a separator so that "ab" in "c" differs from "b" in "ca".
    private static func hash(_ bytes: some Sequence<UInt8>, seed: UInt64) -> UInt64 {
        var value = (seed ^ 0x2F) &* 0x100_0000_01B3
        for byte in bytes { value = (value ^ UInt64(byte)) &* 0x100_0000_01B3 }
        return value
    }
}

extension TreemapRect {
    /// Where this rectangle ends up when `source` is moved and stretched to cover `target`.
    func mapped(from source: TreemapRect, to target: TreemapRect) -> TreemapRect {
        let scaleX = target.width / max(source.width, 1)
        let scaleY = target.height / max(source.height, 1)
        return TreemapRect(
            minX: target.minX + (minX - source.minX) * scaleX, minY: target.minY + (minY - source.minY) * scaleY,
            maxX: target.minX + (maxX - source.minX) * scaleX, maxY: target.minY + (maxY - source.minY) * scaleY)
    }
}
