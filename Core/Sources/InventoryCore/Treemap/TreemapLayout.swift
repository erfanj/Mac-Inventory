/// A rectangle in pixels, with the origin at the top left.
public struct TreemapRect: Sendable, Hashable {
    public var minX: Float
    public var minY: Float
    public var maxX: Float
    public var maxY: Float

    public init(minX: Float, minY: Float, maxX: Float, maxY: Float) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    public var width: Float { maxX - minX }
    public var height: Float { maxY - minY }
    public var area: Float { width * height }

    public func contains(x: Float, y: Float) -> Bool { x >= minX && x < maxX && y >= minY && y < maxY }

    public mutating func inset(by amount: Float) {
        minX += amount
        minY += amount
        maxX -= amount
        maxY -= amount
    }

    /// A rectangle on the way from this one (`progress` is 0) to another (`progress` is 1).
    public func moved(towards other: TreemapRect, by progress: Float) -> TreemapRect {
        TreemapRect(
            minX: minX + (other.minX - minX) * progress, minY: minY + (other.minY - minY) * progress,
            maxX: maxX + (other.maxX - maxX) * progress, maxY: maxY + (other.maxY - maxY) * progress)
    }
}

/// One rectangle of a treemap.
public struct TreemapCell: Sendable {
    public enum Role: UInt8, Sendable {
        /// A folder whose contents are drawn on top of it.
        case folder
        /// A file, or a folder that is drawn as a single tile because it's closed or too small.
        case item
        /// All the items of a folder that are too small to get a tile of their own.
        case remainder
    }

    public var rect: TreemapRect
    /// Slope of the cushion at the left, right, top and bottom edge. It changes linearly in between.
    public var slopes: SIMD4<Float>
    var nodeIndex: UInt32
    /// Position in `TreemapLayout.cells` after the last cell inside this one.
    public internal(set) var end: UInt32
    /// Height of the title bar at the top of a folder, or zero if it has none.
    public var titleHeight: Float = 0
    /// Folders are drawn this much smaller than `rect` on each side, to separate them from each other.
    public var inset: Float = 0
    public var cornerRadius: Float = 0
    /// The kind that decides the colour.
    public var tint: UInt16
    /// How many folders lie between this cell and the displayed folder.
    public var depth: UInt8
    public var role: Role

    /// The item shown. For a remainder, the folder that contains the small items.
    public var node: NodeID { NodeID(Int(nodeIndex)) }
}

/// Divides a rectangle among the contents of a folder, so that every item's area is proportional to its size.
///
/// The division is "squarified" (Bruls, Huizing and van Wijk, 2000): items are placed largest first in rows
/// that keep tiles close to square. The surface follows "Cushion Treemaps" (van Wijk and van de Wetering, 1999),
/// where every folder adds a ridge, so that nested folders read as nested bumps. There are two differences.
/// Folders add only a little, because titles and gaps show them too, and files always get the same ridge, so
/// that they stay distinct at any depth. And instead of the paper's polynomial coefficients, each cell stores
/// the surface's slope at its edges. That's exact, because slopes are linear, and precise for tiny tiles.
public struct TreemapLayout: Sendable {
    public struct Options: Sendable, Hashable {
        public var metric = SizeMetric.allocated
        public var opensPackages = true
        public var showsFreeSpace = false
        public var showsOtherSpace = false
        /// Items that would cover fewer pixels than this are merged into one tile.
        public var minimumTileArea = 14.0
        /// Space between the edge of the outermost folders and their contents, in pixels. Folders inside them
        /// get half.
        public var folderGap = 3.0
        /// Height of the title bar on large folders, in pixels. Zero leaves out titles.
        public var titleHeight = 0.0
        /// How steep the cushion of a single tile is.
        public var tileRidge = 0.52
        /// How steep the cushion under a whole folder is, and how much less steep it gets with each level.
        public var folderRidge = 0.22
        public var ridgeFalloff = 0.85

        public init() {}
    }

    public let root: NodeID
    public let width: Int
    public let height: Int
    /// All cells. Each folder is directly followed by the cells inside it.
    public private(set) var cells: ContiguousArray<TreemapCell>
    /// Identifies each cell in a way that also holds for other scans of the same folder.
    public let keys: [UInt64]
    /// The keys of the displayed folder and the folders around it, outermost first.
    let pathKeys: [UInt64]

    public init(tree: FileTree, root: NodeID, width: Int, height: Int, options: Options = Options()) {
        self.root = root
        self.width = width
        self.height = height
        guard width > 0, height > 0 else {
            (cells, keys, pathKeys) = ([], [], [])
            return
        }
        cells = tree.nodes.withUnsafeBufferPointer { nodes in
            var builder = Builder(nodes: nodes, options: options, root: root.index)
            let bounds = Box(x0: 0, y0: 0, x1: Double(width), y1: Double(height))
            builder.place(root.index, in: bounds, surface: .zero, depth: 0)
            return builder.cells
        }
        (pathKeys, keys) = tree.treemapKeys(root: root, cells: cells)
    }

    /// This layout with every cell where it is at some point of a transition to it. When a transition is
    /// interrupted, the next one starts from there, so that nothing jumps.
    public func stopped(at progress: Float, of transition: TreemapTransition) -> TreemapLayout {
        var layout = self
        for (index, tile) in transition.tiles[transition.staying].enumerated() {
            layout.cells[index].rect = tile.from.moved(towards: tile.to, by: progress)
            layout.cells[index].slopes = tile.fromSlopes + (tile.toSlopes - tile.fromSlopes) * progress
        }
        return layout
    }

    // MARK: Finding cells

    /// The innermost cell at a point. That's a folder if the point is on its title or in the gap around it.
    public func cell(atX x: Float, y: Float) -> Int? {
        var found: Int?
        var index = 0
        var end = cells.count
        while index < end {
            if cells[index].rect.contains(x: x, y: y) {
                found = index
                end = Int(cells[index].end)
                index += 1
            } else {
                index = Int(cells[index].end)
            }
        }
        return found
    }

    /// How many items a remainder stands for, and their total size.
    public func remainder(at position: Int, in tree: FileTree, metric: SizeMetric) -> (items: Int, bytes: Int64) {
        let folder = cells[position].nodeIndex
        var parent = position
        while parent > 0, cells[parent].role != .folder || cells[parent].nodeIndex != folder { parent -= 1 }
        var result = (items: 0, bytes: Int64(0))
        for child in tree.children(of: NodeID(Int(folder))) where !tree[child].flags.contains(.synthetic) {
            result.items += 1
            result.bytes += tree[child].size(metric)
        }
        var index = parent + 1
        while index < Int(cells[parent].end) {
            let cell = cells[index]
            if cell.role != .remainder, !tree[cell.node].flags.contains(.synthetic) {
                result.items -= 1
                result.bytes -= tree[cell.node].size(metric)
            }
            index = Int(cell.end)
        }
        return result
    }

    /// The cell that shows an item, or the smallest visible folder around it if the item is too small to see.
    public func cell(showing id: NodeID, in tree: FileTree) -> Int? {
        var wanted: [Int: Int] = [id.index: .max]
        for (depth, ancestor) in tree.ancestors(of: id).enumerated() { wanted[ancestor.index] = depth }
        var best: (rank: Int, cell: Int)?
        var index = 0
        while index < cells.count {
            if cells[index].role != .remainder, let rank = wanted[Int(cells[index].nodeIndex)] {
                if rank > best?.rank ?? -1 { best = (rank, index) }
                if rank == .max { break }
                index += 1
            } else {
                index = Int(cells[index].end)
            }
        }
        return best?.cell
    }

    /// The cells that show some items, each one once. For those that are too small to see, it's again the smallest visible
    /// folder around them.
    public func cells(showing ids: [NodeID], in tree: FileTree) -> [Int] {
        if ids.count <= 1 { return ids.compactMap { cell(showing: $0, in: tree) } }
        var positions: [NodeID: Int] = [:]
        for (position, cell) in cells.enumerated() where cell.role != .remainder { positions[cell.node] = position }
        var found: Set<Int> = []
        return ids.compactMap { id in
            var current: NodeID? = id
            while let node = current {
                if let position = positions[node] { return found.insert(position).inserted ? position : nil }
                current = tree.parent(of: node)
            }
            return nil
        }
    }
}

private struct Box {
    var x0: Double
    var y0: Double
    var x1: Double
    var y1: Double

    var width: Double { x1 - x0 }
    var height: Double { y1 - y0 }

    func inset(by amount: Double) -> Box { Box(x0: x0 + amount, y0: y0 + amount, x1: x1 - amount, y1: y1 - amount) }
}

private struct Builder {
    let nodes: UnsafeBufferPointer<FileTree.Node>
    let options: TreemapLayout.Options
    let root: Int
    var cells: ContiguousArray<TreemapCell> = []

    /// A chain of folders deeper than this can't have visible differences.
    private static let maximumDepth = 200

    init(nodes: UnsafeBufferPointer<FileTree.Node>, options: TreemapLayout.Options, root: Int) {
        self.nodes = nodes
        self.options = options
        self.root = root
        cells.reserveCapacity(16_384)
    }

    /// Adds the cell for an item and, if it's an open folder with enough room, the cells inside it.
    ///
    /// `surface` holds the slopes that the folders around it have at its edges.
    mutating func place(_ index: Int, in box: Box, surface: SIMD4<Double>, depth: Int) {
        let node = nodes[index]
        let isOpen =
            node.childCount > 0 && depth < Self.maximumDepth
            && (index == root || options.opensPackages || !node.flags.contains(.package))
            && min(box.width, box.height) >= 2 && box.width * box.height >= options.minimumTileArea * 2

        let position = cells.count
        let slopes = raise(surface, by: isOpen ? folderRidge(depth: depth) : options.tileRidge)
        append(index, box, slopes, tint: node.tint, depth: depth, role: isOpen ? .folder : .item)
        guard isOpen else { return }

        // Gaps and titles are only worth their space on folders large enough to be looked at as a group.
        var content = box
        let gap = depth == 1 ? options.folderGap : depth == 2 ? (options.folderGap / 2).rounded(.down) : 0
        if gap > 0, min(box.width, box.height) > 12 * gap {
            content = box.inset(by: gap)
            // The largest radius for which the contents' square corners stay inside the rounded ones.
            let inset = (gap / 3).rounded()
            cells[position].inset = Float(inset)
            cells[position].cornerRadius = Float((gap - inset) * 3)
        }
        if options.titleHeight > 0, (1...3).contains(depth) {
            let room = [5.0, 7.0, 11.0][depth - 1] * options.titleHeight
            if box.width >= room, box.height >= room {
                content.y0 = box.y0 + options.titleHeight
                cells[position].titleHeight = Float(options.titleHeight)
            }
        }

        divide(content, amongChildrenOf: index, outer: box, slopes: slopes, depth: depth + 1)
        if cells.count == position + 1 {  // Nothing inside has a size.
            cells[position].role = .item
            cells[position].titleHeight = 0
            cells[position].inset = 0
            cells[position].cornerRadius = 0
            cells[position].slopes = SIMD4<Float>(raise(surface, by: options.tileRidge))
        }
        cells[position].end = UInt32(cells.count)
    }

    private mutating func append(
        _ index: Int, _ box: Box, _ slopes: SIMD4<Double>, tint: UInt16, depth: Int, role: TreemapCell.Role
    ) {
        cells.append(
            TreemapCell(
                rect: TreemapRect(minX: Float(box.x0), minY: Float(box.y0), maxX: Float(box.x1), maxY: Float(box.y1)),
                slopes: SIMD4<Float>(slopes), nodeIndex: UInt32(index), end: UInt32(cells.count + 1), tint: tint,
                depth: UInt8(clamping: depth), role: role))
    }

    private func size(_ index: Int) -> Int64 {
        let node = nodes[index]
        if node.flags.contains(.removed) { return 0 }
        if node.flags.contains(.synthetic) {
            let isShown = node.kind == BuiltInKind.freeSpace.rawValue ? options.showsFreeSpace : options.showsOtherSpace
            return isShown ? node.allocated : 0
        }
        return node.size(options.metric)
    }

    private mutating func divide(
        _ content: Box, amongChildrenOf folder: Int, outer: Box, slopes: SIMD4<Double>, depth: Int
    ) {
        // Children are stored largest first by allocated size. If that isn't the order needed here, because
        // another size is shown or something was removed, sort a copy.
        let range = nodes[folder].children
        var remaining = 0.0
        var isSorted = true
        var previous = Int64.max
        for index in range {
            let size = size(index)
            if size > previous { isSorted = false }
            previous = size
            remaining += Double(size)
        }
        guard remaining > 0 else { return }
        var order: ContiguousArray<Int> = []
        if !isSorted { order = ContiguousArray(range.sorted { size($0) > size($1) }) }

        @inline(__always)
        func child(_ position: Int) -> Int { isSorted ? range.lowerBound + position : order[position] }

        var free = content
        var position = 0
        while position < range.count {
            let area = free.width * free.height
            let largest = Double(size(child(position)))
            guard area >= 1, largest > 0, remaining > 0 else { return }
            let pixelsPerByte = area / remaining
            if largest * pixelsPerByte < options.minimumTileArea {
                // Everything left is smaller still.
                append(
                    folder, free, raise(surface(at: free, in: outer, slopes), by: options.tileRidge),
                    tint: nodes[child(position)].tint, depth: depth, role: .remainder)
                return
            }

            // Fill a row along the shorter side for as long as that makes its tiles more square.
            let isColumn = free.width >= free.height
            let side = isColumn ? free.height : free.width
            var rowSize = largest
            var next = position + 1
            var worst = worstRatio(row: rowSize, largest: largest, smallest: largest, pixelsPerByte, side)
            while next < range.count {
                let candidate = Double(size(child(next)))
                guard candidate > 0 else { break }
                let ratio = worstRatio(
                    row: rowSize + candidate, largest: largest, smallest: candidate, pixelsPerByte, side)
                if ratio > worst { break }
                worst = ratio
                rowSize += candidate
                next += 1
            }

            // Edges are rounded to whole pixels. Neighbours share an edge, so rounding never leaves holes.
            let thickness = rowSize * pixelsPerByte / side
            let isLastRow = next == range.count || rowSize >= remaining
            var row = free
            if isColumn {
                row.x1 = isLastRow ? free.x1 : min(free.x1, (free.x0 + thickness).rounded())
                free.x0 = row.x1
            } else {
                row.y1 = isLastRow ? free.y1 : min(free.y1, (free.y0 + thickness).rounded())
                free.y0 = row.y1
            }
            if row.width > 0, row.height > 0 {
                var placed = 0.0
                var start = isColumn ? row.y0 : row.x0
                let origin = start
                for item in position..<next {
                    let index = child(item)
                    placed += Double(size(index))
                    let end = item == next - 1 ? origin + side : (origin + side * placed / rowSize).rounded()
                    var tile = row
                    if isColumn { (tile.y0, tile.y1) = (start, end) } else { (tile.x0, tile.x1) = (start, end) }
                    start = end
                    if tile.width > 0, tile.height > 0 {
                        place(index, in: tile, surface: surface(at: tile, in: outer, slopes), depth: depth)
                    }
                }
            }
            remaining -= rowSize
            position = next
        }
    }

    /// How far the most elongated tile of a row is from a square, 1 being a perfect square.
    @inline(__always)
    private func worstRatio(
        row: Double, largest: Double, smallest: Double, _ pixelsPerByte: Double, _ side: Double
    ) -> Double {
        let scaled = row * row * pixelsPerByte / (side * side)
        return max(scaled / smallest, largest / scaled)
    }

    /// The slopes of a folder's surface at the edges of a box inside it.
    @inline(__always)
    private func surface(at box: Box, in outer: Box, _ slopes: SIMD4<Double>) -> SIMD4<Double> {
        let dx = (slopes[1] - slopes[0]) / outer.width
        let dy = (slopes[3] - slopes[2]) / outer.height
        return SIMD4(
            slopes[0] + dx * (box.x0 - outer.x0), slopes[0] + dx * (box.x1 - outer.x0),
            slopes[2] + dy * (box.y0 - outer.y0), slopes[2] + dy * (box.y1 - outer.y0))
    }

    @inline(__always)
    private func raise(_ surface: SIMD4<Double>, by ridge: Double) -> SIMD4<Double> {
        surface + SIMD4(ridge, -ridge, ridge, -ridge)
    }

    private func folderRidge(depth: Int) -> Double {
        // The displayed folder itself stays flat.
        var ridge = depth == 0 ? 0 : options.folderRidge
        for _ in 1..<max(depth, 1) { ridge *= options.ridgeFalloff }
        return ridge
    }
}
