import Foundation
import Testing

@testable import InventoryCore

@Suite struct TreemapTests {
    private func options(gap: Double = 0, title: Double = 0) -> TreemapLayout.Options {
        var options = TreemapLayout.Options()
        options.folderGap = gap
        options.titleHeight = title
        return options
    }

    private func overlap(_ a: TreemapRect, _ b: TreemapRect) -> Bool {
        min(a.maxX, b.maxX) > max(a.minX, b.minX) && min(a.maxY, b.maxY) > max(a.minY, b.minY)
    }

    private func isInside(_ inner: TreemapRect, _ outer: TreemapRect) -> Bool {
        inner.minX >= outer.minX && inner.maxX <= outer.maxX && inner.minY >= outer.minY && inner.maxY <= outer.maxY
    }

    /// Checks that cells nest properly and that neighbours never overlap.
    private func check(_ layout: TreemapLayout) {
        for (index, cell) in layout.cells.enumerated() {
            #expect(cell.rect.width > 0 && cell.rect.height > 0)
            #expect(Int(cell.end) > index && Int(cell.end) <= layout.cells.count)
            #expect(cell.role == .folder ? Int(cell.end) > index + 1 : Int(cell.end) == index + 1)
            guard cell.role == .folder else { continue }
            var children: [TreemapRect] = []
            var child = index + 1
            while child < Int(cell.end) {
                let rect = layout.cells[child].rect
                #expect(isInside(rect, cell.rect))
                #expect(rect.minY >= cell.rect.minY + cell.titleHeight)
                #expect(!children.contains { overlap($0, rect) })
                children.append(rect)
                child = Int(layout.cells[child].end)
            }
        }
    }

    @Test(arguments: [1, 2, 3, 4], [(1200, 800), (300, 900), (37, 41), (3, 500)])
    func cellsNestAndDoNotOverlap(seed: UInt64, size: (Int, Int)) {
        let tree = FileTree.random(seed: seed)
        for options in [options(), options(gap: 2), options(gap: 4, title: 40)] {
            let layout = TreemapLayout(tree: tree, root: .root, width: size.0, height: size.1, options: options)
            #expect(!layout.cells.isEmpty)
            check(layout)
        }
    }

    @Test func tilesCoverEverythingWithoutGaps() {
        let tree = FileTree.random(seed: 8)
        let layout = TreemapLayout(tree: tree, root: .root, width: 700, height: 500, options: options())
        let covered = layout.cells.filter { $0.role != .folder }.reduce(0) { $0 + $1.rect.area }
        #expect(covered == 700 * 500)
    }

    @Test func areaIsProportionalToSize() {
        let tree = FileTree.random(seed: 12)
        let layout = TreemapLayout(tree: tree, root: .root, width: 4_000, height: 3_000, options: options())
        let pixelsPerByte = 12_000_000 / Double(tree[.root].allocated)
        var checked = 0
        for cell in layout.cells where cell.role == .item && cell.rect.area > 2_000 {
            let expected = Double(tree[cell.node].allocated) * pixelsPerByte
            #expect(abs(Double(cell.rect.area) - expected) / expected < 0.12)
            checked += 1
        }
        #expect(checked > 20)
    }

    @Test func equalItemsGetSquareTiles() {
        let tree = FileTree((0..<16).map { .file("\($0)", 100) })
        let layout = TreemapLayout(tree: tree, root: .root, width: 400, height: 400, options: options())
        #expect(layout.cells.count == 17)
        for cell in layout.cells.dropFirst() { #expect(cell.rect.width == 100 && cell.rect.height == 100) }
    }

    @Test func smallItemsShareOneTile() throws {
        let tree = FileTree([.file("big", 1_000_000)] + (0..<500).map { .file("small \($0)", 20) })
        let layout = TreemapLayout(tree: tree, root: .root, width: 200, height: 200, options: options())
        let position = try #require(layout.cells.firstIndex { $0.role == .remainder })
        #expect(layout.cells.count == 3)
        #expect(layout.cells[position].node == .root)
        let rest = layout.smallItems(at: position, in: tree)
        #expect(rest.count == 500)
        #expect(rest.allSatisfy { tree[$0].allocated == 20 })
    }

    @Test func findingCellsAtPoints() {
        let tree = FileTree.random(seed: 4)
        let options = options(gap: 2, title: 16)
        let layout = TreemapLayout(tree: tree, root: .root, width: 300, height: 200, options: options)
        for y in stride(from: Float(0.5), to: 200, by: 7) {
            for x in stride(from: Float(0.5), to: 300, by: 7) {
                // Later cells are inside earlier ones, so the last hit is the innermost.
                let expected = layout.cells.lastIndex { $0.rect.contains(x: x, y: y) }
                #expect(layout.cell(atX: x, y: y) == expected)
            }
        }
        for (x, y): (Float, Float) in [(-1, 5), (5, -1), (300, 5), (5, 200)] { #expect(layout.cell(atX: x, y: y) == nil) }
    }

    @Test func findingTheCellOfAnItem() throws {
        let tree = FileTree([
            .folder("a", [.folder("b", [.file("huge", 1_000_000), .file("tiny", 1)])]), .file("c", 500_000),
        ])
        let layout = TreemapLayout(tree: tree, root: .root, width: 400, height: 300, options: options())
        let huge = try #require(layout.cell(showing: try tree.id("a/b/huge"), in: tree))
        #expect(layout.cells[huge].node == (try tree.id("a/b/huge")))
        let tiny = try #require(layout.cell(showing: try tree.id("a/b/tiny"), in: tree))
        #expect(layout.cells[tiny].node == (try tree.id("a/b")), "Too small to see, so its folder is found")

        let zoomed = TreemapLayout(tree: tree, root: try tree.id("a/b"), width: 400, height: 300, options: options())
        #expect(zoomed.cell(showing: try tree.id("c"), in: tree) == nil)
        #expect(zoomed.cell(showing: try tree.id("a/b"), in: tree) == 0)
    }

    @Test func closedPackagesAreOneTile() throws {
        let tree = FileTree([.folder("Tool.app", [.file("a", 500), .file("b", 400)]), .file("c", 300)])
        var closed = options()
        closed.opensPackages = false
        let app = try tree.id("Tool.app")
        #expect(TreemapLayout(tree: tree, root: .root, width: 200, height: 200, options: closed).cells.count == 3)
        #expect(TreemapLayout(tree: tree, root: .root, width: 200, height: 200, options: options()).cells.count == 5)
        #expect(TreemapLayout(tree: tree, root: app, width: 200, height: 200, options: closed).cells.count == 3)
    }

    @Test func removedItemsDisappearAndOthersGrow() throws {
        var tree = FileTree([.file("a", 600), .file("b", 300), .file("c", 100)])
        _ = tree.remove(try tree.id("a"))
        let layout = TreemapLayout(tree: tree, root: .root, width: 100, height: 100, options: options())
        #expect(layout.cells.dropFirst().map { tree.name(of: $0.node) } == ["b", "c"])
        #expect(layout.cells[1].rect.area == 7_500)
    }

    @Test func spaceEntriesOnlyShowOnRequest() {
        var tree = FileTree([.file("a", 600), .file("b", 300)])
        tree.setVolumeSpace(free: 900, other: 200)
        func names(free: Bool, other: Bool) -> [String] {
            var options = options()
            (options.showsFreeSpace, options.showsOtherSpace) = (free, other)
            let layout = TreemapLayout(tree: tree, root: .root, width: 100, height: 100, options: options)
            return layout.cells.dropFirst().map { tree.name(of: $0.node) }
        }
        #expect(names(free: false, other: false) == ["a", "b"])
        #expect(names(free: true, other: false) == ["Free space", "a", "b"])
        #expect(names(free: true, other: true) == ["Free space", "a", "b", "System & hidden space"])
    }

    @Test func logicalSizesReorderTiles() {
        let tree = FileTree([.file("sparse", 100, logical: 10_000), .file("dense", 5_000, logical: 4_000)])
        var options = options()
        #expect(TreemapLayout(tree: tree, root: .root, width: 90, height: 90, options: options).cells[1].node.index == 1)
        options.metric = .logical
        let layout = TreemapLayout(tree: tree, root: .root, width: 90, height: 90, options: options)
        #expect(tree.name(of: layout.cells[1].node) == "sparse")
        #expect(layout.cells[1].rect.area > layout.cells[2].rect.area)
    }

    @Test func nothingToShow() {
        let empty = FileTree([])
        let layout = TreemapLayout(tree: empty, root: .root, width: 100, height: 100)
        #expect(layout.cells.count == 1)
        #expect(layout.cells[0].role == .item)
        #expect(TreemapLayout(tree: empty, root: .root, width: 0, height: 100).cells.isEmpty)
        #expect(TreemapLayout(tree: empty, root: .root, width: 0, height: 100).cell(atX: 0, y: 0) == nil)
    }

    @Test func veryDeepFolders() throws {
        var item = Item.file("bottom", 1_000)
        // More than the map ever shows.
        for level in 0..<250 { item = .folder("\(level)", [item]) }
        let (tree, options) = (FileTree([item]), options(gap: 2, title: 20))
        // Each folder is a call inside another one. In the app, there's a lot more room for that on the main thread.
        let layout = try withStack(of: 512 << 10) {
            TreemapLayout(tree: tree, root: .root, width: 500, height: 500, options: options)
        }
        check(layout)
        #expect(layout.cell(atX: 250, y: 250) == layout.cells.count - 1)
    }

    @Test func imageShowsCategoryColors() throws {
        let tree = FileTree([.folder("a", [.file("x.mov", 1_000)]), .folder("b", [.file("y.jpg", 1_000)])])
        for dark in [false, true] {
            let layout = TreemapLayout(tree: tree, root: .root, width: 400, height: 200, options: options(gap: 4, title: 20))
            let colors = TreemapColors(.kind, for: layout, of: tree, metric: .allocated, dark: dark)
            let image = TreemapImage(layout: layout, colors: colors, dark: dark)
            #expect(image.pixels.count == 400 * 200 * 4)
            func pixel(_ x: Int, _ y: Int) -> [Int] { (0..<3).map { Int(image.pixels[(y * 400 + x) * 4 + $0]) } }
            func bytes(_ color: SRGBColor) -> [Int] { [color.red, color.green, color.blue].map { Int($0 * 255 + 0.5) } }
            func distance(_ a: [Int], _ b: [Int]) -> Int { zip(a, b).map { abs($0 - $1) }.max()! }
            // In the middle of a tile the surface is nearly flat, so it has nearly the pure colour.
            #expect(distance(pixel(100, 110), bytes(FileCategory.video.color(dark: dark))) < 12)
            #expect(distance(pixel(300, 110), bytes(FileCategory.images.color(dark: dark))) < 12)
            #expect(pixel(100, 8) == bytes(TreemapShading.standard(dark: dark).folders[0]))
            #expect(pixel(1, 100) == bytes(TreemapShading.standard(dark: dark).folders[0]))
        }
    }
}

@Suite struct TransitionTests {
    private let bounds = (width: 800, height: 600)

    private func layout(_ tree: FileTree, _ root: NodeID = .root, options: TreemapLayout.Options = .init()) -> TreemapLayout {
        TreemapLayout(tree: tree, root: root, width: bounds.width, height: bounds.height, options: options)
    }

    /// Whatever the two layouts are, a transition has to start as the old one and end as the new one.
    private func check(_ old: TreemapLayout, _ new: TreemapLayout) -> TreemapTransition {
        let transition = TreemapTransition(from: old, to: new)
        let staying = transition.tiles.filter { $0.change != .leaves }
        #expect(staying.map(\.cell) == Array(new.cells.indices))
        #expect(staying.map(\.to) == new.cells.map(\.rect))
        #expect(staying.map(\.toSlopes) == new.cells.map(\.slopes))

        let before = Set(transition.tiles.filter { $0.change != .appears }.map(\.from))
        #expect(before == Set(old.cells.map(\.rect)))
        #expect(transition.tiles.filter { $0.change != .appears }.count == old.cells.count)
        for tile in transition.tiles {
            #expect(tile.from.width >= 0 && tile.from.height >= 0 && tile.to.width >= 0 && tile.to.height >= 0)
            #expect([tile.from, tile.to].allSatisfy { $0.minX.isFinite && $0.maxX.isFinite && $0.minY.isFinite && $0.maxY.isFinite })
        }
        // Everything has to be drawn after the folder it's in, or that would cover it. For tiles that stay, this
        // follows from the order of the new cells.
        var order = [Int](repeating: -1, count: old.cells.count)
        for (position, tile) in transition.tiles.enumerated() where tile.change != .appears {
            order[tile.oldCell ?? tile.cell] = position
        }
        #expect(!order.contains(-1))
        for (index, cell) in old.cells.enumerated() {
            #expect(!order[index..<Int(cell.end)].contains { $0 < order[index] })
        }
        // Files that go hide what appears.
        for (index, tile) in transition.tiles.enumerated() where tile.change == .leaves {
            #expect(old.cells[tile.cell].role == .folder || index >= transition.staying.upperBound)
        }
        return transition
    }

    @Test func nothingMovesBetweenEqualLayouts() {
        let tree = FileTree.random(seed: 2)
        let transition = check(layout(tree), layout(tree))
        #expect(transition.tiles.allSatisfy { $0.change == .moves && $0.from == $0.to })
    }

    @Test func interruptedTransitionsContinueWhereTilesAre() throws {
        let tree = FileTree.random(seed: 3)
        let folder = try #require(tree.children(of: .root).first { tree.children(of: $0).count > 3 })
        let (outside, inside) = (layout(tree), layout(tree, folder))
        for (old, new) in [(outside, inside), (inside, outside)] {
            let first = check(old, new)
            let stopped = new.stopped(at: 0.25, of: first)
            // Going back reverses the way of every tile that's still there.
            let second = check(stopped, old)
            let onScreen = Dictionary(uniqueKeysWithValues: zip(new.keys, first.tiles[first.staying]))
            for (index, tile) in second.tiles[second.staying].enumerated() where tile.change == .moves {
                let before = try #require(onScreen[old.keys[index]])
                #expect(tile.from == before.from.moved(towards: before.to, by: 0.25))
            }
        }
        // Also when no transition was going on.
        #expect(outside.stopped(at: 1, of: check(inside, outside)).cells.map(\.rect) == outside.cells.map(\.rect))
    }

    @Test func zoomingInAndOut() throws {
        let tree = FileTree.random(seed: 3)
        let folder = try #require(tree.children(of: .root).first { tree.children(of: $0).count > 3 })
        let (outside, inside) = (layout(tree), layout(tree, folder))
        let place = outside.cells[try #require(outside.cell(showing: folder, in: tree))].rect
        let full = TreemapRect(minX: 0, minY: 0, maxX: 800, maxY: 600)

        let zoomIn = check(outside, inside)
        let grows = try #require(zoomIn.tiles.first { $0.change != .leaves })
        #expect(grows.from == place && grows.to == full)
        // Everything else is pushed out of view.
        for tile in zoomIn.tiles where tile.change == .leaves && !tree.isInside(outside.cells[tile.cell].node, folder) {
            guard outside.cells[tile.cell].role == .item else { continue }
            #expect(tile.to.maxX <= 0.5 || tile.to.minX >= 799.5 || tile.to.maxY <= 0.5 || tile.to.minY >= 599.5)
        }

        let zoomOut = check(inside, outside)
        let shrinks = try #require(zoomOut.tiles.first { $0.change != .leaves && outside.cells[$0.cell].node == folder })
        #expect(shrinks.from == full && shrinks.to == place)
        for tile in zoomOut.tiles where tile.change == .appears && !tree.isInside(outside.cells[tile.cell].node, folder) {
            guard outside.cells[tile.cell].role == .item else { continue }
            #expect(tile.from.maxX <= 0.5 || tile.from.minX >= 799.5 || tile.from.maxY <= 0.5 || tile.from.minY >= 599.5)
        }
    }

    @Test func zoomingToSomethingTooSmallToSee() throws {
        let tree = FileTree([
            .folder("big", [.file("huge", 100_000_000), .folder("tiny", [.file("a", 20), .file("b", 10)])]),
            .file("other", 50_000_000),
        ])
        let tiny = try tree.id("big/tiny")
        let outside = layout(tree)
        let big = outside.cells[try #require(outside.cell(showing: try tree.id("big"), in: tree))].rect
        let zoomIn = check(outside, layout(tree, tiny))
        #expect(zoomIn.tiles.first { $0.change != .leaves }?.from == big)
        let zoomOut = check(layout(tree, tiny), outside)
        #expect(zoomOut.tiles.first { $0.change == .leaves }?.to == big)
    }

    @Test func foldersThatGetTooSmall() throws {
        // In "a", "b" is large enough to show what's in it. From further away, only "a" itself can be seen.
        let tree = FileTree([
            .folder("a", [.folder("b", [.file("x", 2_500), .file("y", 1_500)]), .file("c", 900_000)]),
            .file("d", 170_000_000),
        ])
        let (outside, inside) = (layout(tree), layout(tree, try tree.id("a")))
        let small = try tree.id("a/b")
        #expect(inside.cells.contains { $0.node == small && $0.role == .folder })
        #expect(!outside.cells.contains { $0.node == small } && outside.cells.count { $0.role == .folder } == 2)
        _ = check(inside, outside)
        _ = check(outside, inside)
    }

    @Test func unrelatedFolders() throws {
        let tree = FileTree([
            .folder("a", [.file("x", 500), .file("y", 400)]), .folder("b", [.file("x", 300), .file("z", 200)]),
        ])
        let folders = tree.children(of: .root)
        let transition = check(layout(tree, folders[0]), layout(tree, folders[1]))
        #expect(!transition.tiles.contains { $0.change == .moves })
        _ = check(layout(tree), layout(FileTree(root: "/elsewhere", [.file("x", 1)])))
    }

    @Test func deleting() throws {
        let tree = FileTree.random(seed: 7)
        var changed = tree
        let victim = tree.largestFiles(in: .root, limit: 1, metric: .allocated, opensPackages: true)[0]
        _ = changed.remove(victim)
        let old = layout(tree)
        let transition = check(old, layout(changed))
        let leaving = transition.tiles.filter { $0.change == .leaves }.map { old.cells[$0.cell].node }
        #expect(leaving.contains(victim))
    }

    @Test func rescanningKeepsTilesInPlace() throws {
        // The same folders and files get other numbers in another scan.
        let items: [Item] = [.folder("a", [.file("x", 500), .file("y", 400)]), .folder("b", [.file("z", 300)])]
        let transition = check(layout(FileTree(items)), layout(FileTree(items + [.file("new", 50)])))
        let new = transition.tiles.filter { $0.change == .appears }
        #expect(new.count == 1)
        #expect(!transition.tiles.contains { $0.change == .leaves })
    }

    @Test func packagesOpeningAndClosing() {
        let tree = FileTree.random(seed: 14)
        var closed = TreemapLayout.Options()
        closed.opensPackages = false
        _ = check(layout(tree), layout(tree, options: closed))
        _ = check(layout(tree, options: closed), layout(tree))
    }
}
