import Foundation
import Testing

@testable import InventoryCore

@Suite struct AgeAndFilterTests {
    private static let day: UInt32 = 24 * 60 * 60
    private let now: UInt32 = 1_800_000_000

    private func file(_ name: String, _ size: Int64, days: UInt32) -> Item {
        .file(name, size, modified: now - days * Self.day - 60)
    }

    // MARK: Ages

    @Test func agesHaveClearLimits() {
        let day = Self.day
        func age(_ seconds: UInt32) -> FileAge { FileAge(modified: now - seconds, at: now) }
        #expect(age(0) == .week)
        #expect(age(7 * day - 1) == .week)
        #expect(age(7 * day) == .month)
        #expect(age(30 * day) == .year)
        #expect(age(365 * day) == .twoYears)
        #expect(age(730 * day) == .fiveYears)
        #expect(age(1_825 * day) == .fiveYears)
        #expect(age(1_826 * day) == .older)
        #expect(FileAge(modified: 1, at: now) == .older)
        #expect(FileAge(modified: 0, at: now) == .unknown)
        #expect(FileAge(modified: .max, at: now) == .week, "Some clocks are wrong")
        #expect(FileAge(modified: now, at: 0) == .week)
    }

    @Test func datesFitIntoATree() {
        #expect(Date(timeIntervalSince1970: 1_800_000_000.9).treeSeconds == 1_800_000_000)
        #expect(Date.distantPast.treeSeconds == 0)
        #expect(Date.distantFuture.treeSeconds == .max)
    }

    @Test(arguments: [false, true]) func agesAddUp(opensPackages: Bool) {
        let tree = FileTree.random(seed: 14)
        for metric in SizeMetric.allCases {
            let usage = tree.ages(in: .root, metric: metric, opensPackages: opensPackages, at: FileTree.randomNow)
            #expect(usage.map(\.age) == FileAge.allCases)
            #expect(usage.reduce(0) { $0 + $1.bytes } == tree[.root].size(metric))
            let kinds = tree.usage(in: .root, metric: metric, opensPackages: opensPackages)
            #expect(usage.reduce(0) { $0 + $1.files } == kinds.reduce(0) { $0 + $1.files })
        }
    }

    @Test func aClosedPackageIsAsOldAsItsNewestFile() throws {
        let tree = FileTree([
            .folder("Tool.app", [file("a", 100, days: 900), file("b", 10, days: 3)]), file("old", 50, days: 4_000),
        ])
        func ages(_ opensPackages: Bool) -> [FileAge: Int64] {
            let usage = tree.ages(in: .root, metric: .allocated, opensPackages: opensPackages, at: now)
            return Dictionary(uniqueKeysWithValues: usage.map { ($0.age, $0.bytes) })
        }
        #expect(ages(false) == [.week: 110, .older: 50])
        #expect(ages(true) == [.week: 10, .fiveYears: 100, .older: 50])
    }

    // MARK: Filters

    private func picked(_ filter: FileFilter, in tree: FileTree, opensPackages: Bool = true) -> Set<String> {
        let items = tree.items(pickedBy: filter, metric: .allocated, opensPackages: opensPackages, at: now)
        return Set(tree.allIDs.filter(items.contains).map { String(tree.path(of: $0).dropFirst("/scan/".count)) })
    }

    @Test func filtersPickFiles() {
        let tree = FileTree([
            .folder("Movies", [file("new.mov", 900, days: 1), file("old.mov", 800, days: 800), file("tiny.mov", 2, days: 800)]),
            .folder("Notes", [file("a.txt", 10, days: 400), file("b.txt", 11, days: 1)]),
            .file("no date", 5_000, modified: 0),
        ])
        #expect(picked(FileFilter(minimumSize: 800), in: tree) == ["", "Movies", "Movies/new.mov", "Movies/old.mov", "no date"])
        #expect(picked(FileFilter(age: .before(days: 365)), in: tree) == ["Movies/old.mov", "Movies/tiny.mov", "Notes/a.txt"])
        #expect(picked(FileFilter(age: .within(days: 7)), in: tree) == ["Movies", "Movies/new.mov", "Notes", "Notes/b.txt"])
        #expect(picked(FileFilter(minimumSize: 11, age: .within(days: 2)), in: tree) == [
            "Movies", "Movies/new.mov", "Notes", "Notes/b.txt",
        ])
        #expect(picked(FileFilter(minimumSize: 10_000), in: tree) == [])
        #expect(FileFilter().isEmpty && !FileFilter(minimumSize: 1).isEmpty && !FileFilter(age: .within(days: 1)).isEmpty)
    }

    @Test func aClosedPackageIsPickedAsAWhole() {
        let tree = FileTree([
            .folder("Big.app", [.folder("Contents", [file("a", 60, days: 1), file("b", 60, days: 900)])]),
            .folder("Small.app", [file("c", 9, days: 1)]),
        ])
        let filter = FileFilter(minimumSize: 100)
        #expect(picked(filter, in: tree) == [])
        #expect(picked(filter, in: tree, opensPackages: false) == [
            "", "Big.app", "Big.app/Contents", "Big.app/Contents/a", "Big.app/Contents/b",
        ])
        #expect(picked(FileFilter(age: .before(days: 365)), in: tree, opensPackages: false) == [])
    }

    @Test func whatIsGoneIsNotPicked() throws {
        var tree = FileTree([.folder("a", [file("big", 500, days: 1), file("small", 400, days: 1)])])
        tree.removeExistingItem(try tree.id("a/big"))
        tree.setVolumeSpace(free: 1_000_000, other: 1_000_000)
        let items = tree.items(pickedBy: FileFilter(minimumSize: 450), metric: .allocated, opensPackages: true, at: now)
        #expect(tree.nodes.indices.allSatisfy { !items.contains(NodeID($0)) })
    }

    /// What can happen to a tree after the scan. None of it may change the result.
    enum Situation: CaseIterable { case new, wholeDisk, scannedAgain, thrownAway }

    @Test(arguments: [false, true], Situation.allCases)
    func pickedFilesAddUp(opensPackages: Bool, situation: Situation) throws {
        var tree = FileTree.random(seed: 15)
        let items = tree.children(of: tree.children(of: .root)[0])
        let folder = try #require(items.first { tree[$0].fileCount > 50 })
        switch situation {
        case .new: break
        case .wholeDisk: tree.setVolumeSpace(free: 9_000_000, other: 5_000_000)
        case .scannedAgain:
            for seed in 1...3 as ClosedRange<UInt64> { tree.replaceContents(of: folder, with: .random(seed: seed)) }
        case .thrownAway:
            let thrown = items.filter { $0 != folder } + [tree.children(of: folder)[0]]
            #expect(tree.remove(thrown) == thrown)
        }
        for filter in [
            FileFilter(minimumSize: 100_000), FileFilter(age: .before(days: 700)),
            FileFilter(minimumSize: 5_000, age: .within(days: 1_000)),
        ] {
            for metric in SizeMetric.allCases {
                let items = tree.items(pickedBy: filter, metric: metric, opensPackages: opensPackages, at: FileTree.randomNow)
                var expected: [NodeID: Int64] = [:]
                tree.visitFiles(in: .root, opensPackages: opensPackages) { index, node in
                    guard filter.includes(node, metric, at: FileTree.randomNow) else { return }
                    for folder in tree.ancestors(of: NodeID(index)) { expected[folder, default: 0] += node.size(metric) }
                    #expect(items.contains(NodeID(index)))
                }
                for id in tree.allIDs where tree[id].isDirectory && tree.isExpandable(id, opensPackages: opensPackages) {
                    if tree.ancestors(of: id).contains(where: { !tree.isExpandable($0, opensPackages: opensPackages) }) { continue }
                    let bytes = expected[id] ?? 0
                    #expect(items.contains(id) == (bytes > 0 && bytes * 2 >= tree[id].size(metric)))
                }
                let usage = tree.usage(in: .root, metric: metric, opensPackages: opensPackages, where: items.contains)
                #expect(usage.reduce(0) { $0 + $1.bytes } == expected[.root] ?? 0)
                let largest = tree.largestFiles(
                    in: .root, limit: 50, metric: metric, opensPackages: opensPackages, where: items.contains)
                #expect(largest.allSatisfy(items.contains))
                #expect(largest.count == min(50, usage.reduce(0) { $0 + $1.files }) || filter.minimumSize == nil)
            }
        }
    }

    @Test func aSearchOnlyFindsWhatIsPicked() throws {
        let tree = FileTree([
            .folder("films", [file("film 1", 900, days: 1), file("notes", 5, days: 1)]), file("film 2", 10, days: 1),
        ])
        let items = tree.items(pickedBy: FileFilter(minimumSize: 100), metric: .allocated, opensPackages: true, at: now)
        let matches = tree.search(for: "film", in: .root, limit: 9, metric: .allocated, where: items.contains)
        #expect(matches.items.map(tree.name(of:)) == ["films"])
        #expect(!matches.touched.contains(try tree.id("film 2")))
    }

    // MARK: Colours

    private func layout(of tree: FileTree, metric: SizeMetric = .allocated) -> TreemapLayout {
        var options = TreemapLayout.Options()
        options.metric = metric
        return TreemapLayout(tree: tree, root: .root, width: 600, height: 400, options: options)
    }

    @Test func tilesHaveTheColorOfTheirAge() throws {
        let tree = FileTree.random(seed: 16)
        let layout = layout(of: tree)
        let colors = TreemapColors(
            .age(at: FileTree.randomNow), for: layout, of: tree, metric: .allocated, dark: false)
        #expect(colors.groups.count == layout.cells.count)
        for (index, cell) in layout.cells.enumerated() {
            let items = cell.role == .remainder ? layout.smallItems(at: index, in: tree) : [cell.node]
            let newest = try #require(items.map { tree[$0].modified }.max())
            let age = FileAge(modified: newest, at: FileTree.randomNow)
            #expect(colors.groups[index] == age.rawValue)
            #expect(colors[index] == age.color(dark: false))
        }
        #expect(Set(colors.groups).count == FileAge.allCases.count)
    }

    @Test func theStrongerTheColorTheMoreIsNew() throws {
        let names = ["new", "tripled", "a third more", "hardly more", "same", "hardly less", "almost gone"]
        let earlier = FileTree(zip(names.dropFirst(), [500, 1_000, 1_000, 1_000, 1_010, 9_000]).map { .file($0, $1) })
        let tree = FileTree(zip(names, [1_000, 1_500, 1_500, 1_001, 1_000, 1_000, 900]).map { .file($0, $1) })
        let comparison = try #require(TreeComparison(of: tree, with: earlier))
        let layout = layout(of: tree)
        for dark in [false, true] {
            let colors = TreemapColors(.change(comparison), for: layout, of: tree, metric: .allocated, dark: dark)
            let positions = try names.map { name in
                let id = try tree.id(name)
                return colors.positions[try #require(layout.cells.firstIndex { $0.node == id && $0.role == .item })]
            }
            #expect(positions == [8, 7, 7, 5, 4, 3, 0])
            #expect(TreeComparison.Change.allCases.allSatisfy { colors.palette.contains($0.color(dark: dark)) })
        }
    }

    /// The list of files uses the same colours as the map.
    @Test func itemsHaveTheColorOfTheirTile() throws {
        let tree = FileTree.random(seed: 17)
        let comparison = try #require(TreeComparison(of: tree, with: FileTree.random(seed: 18)))
        let layout = layout(of: tree)
        for coloring in [TreemapColoring.kind, .age(at: FileTree.randomNow), .change(comparison)] {
            let colors = TreemapColors(coloring, for: layout, of: tree, metric: .allocated, dark: true)
            let isSame = layout.cells.enumerated().allSatisfy { index, cell in
                cell.role == .remainder
                    || colors[index] == coloring.color(of: cell.node, in: tree, metric: .allocated, dark: true)
            }
            #expect(isSame)
        }
    }

    @Test func tilesStandOutOrAreDimmed() throws {
        let small = (0..<300).map { Item.file("small \($0)", $0 < 100 ? 40 : 10) }
        let tree = FileTree([.file("film.mov", 900_000), .folder("Notes", [.file("big.txt", 300_000)] + small)])
        let layout = layout(of: tree)
        func position(_ path: String) throws -> Int {
            let id = try tree.id(path)
            return try #require(layout.cells.firstIndex { $0.node == id && $0.role == .item })
        }
        let (film, big) = (try position("film.mov"), try position("Notes/big.txt"))
        let rest = try #require(layout.cells.firstIndex { $0.role == .remainder })
        func standOut(
            _ filter: FileFilter? = nil, _ text: String? = nil, where isHighlighted: (Int) -> Bool = { _ in true }
        ) -> [Float] {
            let picked = filter.map { tree.items(pickedBy: $0, metric: .allocated, opensPackages: true, at: now) }
            let found = text.map { tree.search(for: $0, in: .root, limit: 9, metric: .allocated).touched }
            let emphasis = layout.emphasis(
                of: tree, metric: .allocated, picked: picked, found: found, where: isHighlighted)
            return [film, big, rest].map { emphasis[$0] }
        }
        #expect(standOut() == [1, 1, 1])
        #expect(standOut(FileFilter(minimumSize: 300_000)) == [1, 1, 0])
        #expect(standOut(FileFilter(minimumSize: 400_000)) == [1, 0, 0])
        // The larger ones of the small files are two thirds of that tile.
        #expect(standOut(FileFilter(minimumSize: 20)) == [1, 1, 1])
        #expect(standOut(FileFilter(minimumSize: 41)) == [1, 1, 0])
        #expect(standOut(nil, "film") == [1, 0, 0])
        #expect(standOut(nil, "big") == [0, 1, 0], "The folder around it has a match, but that tile hasn't")
        #expect(standOut(nil, "small 7") == [0, 0, 1])
        #expect(standOut(FileFilter(minimumSize: 20), "small 200") == [0, 0, 1])
        #expect(standOut(nil, "notes") == [0, 1, 1])
        #expect(standOut(FileFilter(minimumSize: 20), "i") { $0 != film } == [0, 1, 0])
    }

    @Test func smallItemsAreSummedUp() throws {
        let small = (0..<400).map { Item.file("small \($0)", 20) }
        let earlier = FileTree([.file("big", 1_000_000)] + small.dropLast(200))
        let tree = FileTree([.file("big", 1_000_000)] + small)
        let layout = layout(of: tree)
        let position = try #require(layout.cells.firstIndex { $0.role == .remainder })
        func group(_ tree: FileTree, _ earlier: FileTree) throws -> UInt8 {
            let comparison = try #require(TreeComparison(of: tree, with: earlier))
            return TreemapColors(.change(comparison), for: layout, of: tree, metric: .allocated, dark: false).groups[position]
        }
        #expect(try group(tree, earlier) == TreeComparison.Change.larger.rawValue)
        #expect(try group(tree, tree) == TreeComparison.Change.same.rawValue)
        #expect(try group(tree, FileTree([.file("big", 1_000_000)])) == TreeComparison.Change.new.rawValue)
    }
}
