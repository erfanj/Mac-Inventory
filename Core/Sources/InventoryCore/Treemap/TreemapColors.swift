/// What the colours of a treemap stand for.
public enum TreemapColoring: Sendable {
    /// What sort of file it is.
    case kind
    /// When it was last changed, seen from a moment in seconds since 1970. For a folder, the newest file in it counts.
    case age(at: UInt32)
    /// What has happened to its size since an earlier scan. The more of it is new, the stronger is the colour.
    case change(TreeComparison)
}

extension TreemapColoring {
    /// The colour of a single item, the same as on a treemap where it has a tile of its own.
    public func color(of id: NodeID, in tree: FileTree, metric: SizeMetric, dark: Bool) -> SRGBColor {
        switch self {
        case .kind: return tree.kinds[Int(tree[id].tint)].category.color(dark: dark)
        case .age(let now): return FileAge(modified: tree[id].modified, at: now).color(dark: dark)
        case .change(let comparison):
            let (change, share) = comparison.change(of: [id], in: tree, metric)
            return TreeComparison.palette(dark: dark)[Int(TreeComparison.palettePosition(of: change, share: share))]
        }
    }
}

/// The colour of every tile of a treemap.
public struct TreemapColors: Sendable {
    public let palette: [SRGBColor]
    /// For each cell, where its colour is in the palette.
    let positions: ContiguousArray<UInt8>
    /// For each cell, the raw value of its `FileCategory`, `FileAge` or `TreeComparison.Change`.
    public let groups: ContiguousArray<UInt8>

    /// The colour of a cell.
    public subscript(cell: Int) -> SRGBColor { palette[Int(positions[cell])] }

    public init(
        _ coloring: TreemapColoring, for layout: TreemapLayout, of tree: FileTree, metric: SizeMetric, dark: Bool
    ) {
        switch coloring {
        case .kind:
            palette = FileCategory.allCases.map { $0.color(dark: dark) }
            groups = ContiguousArray(layout.cells.map { tree.kinds[Int($0.tint)].category.rawValue })
            positions = groups
        case .age(let now):
            palette = FileAge.allCases.map { $0.color(dark: dark) }
            groups = ContiguousArray(layout.cells.indices.map { cell in
                let newest = layout.items(shownBy: cell, in: tree).map { tree[$0].modified }.max() ?? 0
                return FileAge(modified: newest, at: now).rawValue
            })
            positions = groups
        case .change(let comparison):
            palette = TreeComparison.palette(dark: dark)
            let changes = layout.cells.indices.map { cell in
                comparison.change(of: layout.items(shownBy: cell, in: tree), in: tree, metric)
            }
            groups = ContiguousArray(changes.map(\.change.rawValue))
            positions = ContiguousArray(changes.map { TreeComparison.palettePosition(of: $0.change, share: $0.share) })
        }
    }
}

extension TreemapLayout {
    fileprivate func items(shownBy cell: Int, in tree: FileTree) -> [NodeID] {
        cells[cell].role == .remainder ? smallItems(at: cell, in: tree) : [cells[cell].node]
    }

    /// For each cell, 1 if it should stand out and 0 if it should be dimmed.
    ///
    /// - Parameters:
    ///   - picked: What a filter picks. If a tile stands for several items, that has to be at least half of it.
    ///   - found: What a search has found. If a tile stands for several items, one of them is enough.
    ///   - isHighlighted: Whether a cell belongs to what's highlighted.
    public func emphasis(
        of tree: FileTree, metric: SizeMetric, picked: NodeSet?, found: NodeSet?,
        where isHighlighted: (_ cell: Int) -> Bool = { _ in true }
    ) -> [Float] {
        cells.indices.map { cell in
            guard isHighlighted(cell) else { return 0 }
            if picked == nil, found == nil { return 1 }
            let items = items(shownBy: cell, in: tree)
            if let found, !items.contains(where: found.contains) { return 0 }
            if let picked {
                let bytes = items.reduce(Int64(0)) { picked.contains($1) ? $0 + tree[$1].size(metric) : $0 }
                let rest = items.reduce(Int64(0)) { picked.contains($1) ? $0 : $0 + tree[$1].size(metric) }
                if bytes == 0 || bytes < rest { return 0 }
            }
            return 1
        }
    }
}

// MARK: - Palettes

extension FileAge {
    /// One colour that gets further away from the background with age, because what's old is what people look for.
    ///
    /// `docs/DESIGN.md` has the measured distances. Measure again before changing a value.
    public func color(dark: Bool) -> SRGBColor {
        switch self {
        case .week: SRGBColor(hex: dark ? 0x2C4A96 : 0x57B8E3)
        case .month: SRGBColor(hex: dark ? 0x326AB9 : 0x2199D6)
        case .year: SRGBColor(hex: dark ? 0x368CDC : 0x007AC1)
        case .twoYears: SRGBColor(hex: dark ? 0x51AEF2 : 0x005BA8)
        case .fiveYears: SRGBColor(hex: dark ? 0x85CFFB : 0x093C8E)
        case .older: SRGBColor(hex: dark ? 0xC4ECFE : 0x11206A)
        case .unknown: SRGBColor(hex: dark ? 0x4B4D53 : 0xC3C6CD)
        }
    }
}

extension TreeComparison {
    /// From what has lost most to what has grown most, with everything that's the same in the middle. Then follows what
    /// nobody knows about.
    static func palette(dark: Bool) -> [SRGBColor] {
        let colors: [UInt32] =
            dark
            ? [0x4996F5, 0x4D85CE, 0x4E74A6, 0x4E6381, 0x4B4D53, 0x7D5B4F, 0xA46449, 0xCC6B3E, 0xF47129, 0x333539]
            : [0x1968DA, 0x4880D9, 0x6F97D7, 0x94ACD4, 0xC3C6CD, 0xD6AB9E, 0xE19479, 0xEA7A4E, 0xF05C04, 0xDCDEE4]
        return colors.map(SRGBColor.init(hex:))
    }

    /// - Parameter share: Which part of something is new, or which part of what was there is gone. From 0 to 1.
    static func palettePosition(of change: Change, share: Double) -> UInt8 {
        let step: UInt8 = share < 0.1 ? 1 : share < 0.33 ? 2 : share < 0.67 ? 3 : 4
        return switch change {
        case .new: 8
        case .larger: 4 + step
        case .same: 4
        case .smaller: 4 - step
        case .gone: 0
        case .unknown: 9
        }
    }
}

extension TreeComparison.Change {
    /// The colour that stands for it. On the map, what has hardly changed is closer to the colour of what's the same.
    public func color(dark: Bool) -> SRGBColor {
        TreeComparison.palette(dark: dark)[Int(TreeComparison.palettePosition(of: self, share: 0.5))]
    }
}
