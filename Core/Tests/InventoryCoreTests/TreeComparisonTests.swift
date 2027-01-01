import Testing

@testable import InventoryCore

@Suite struct TreeComparisonTests {
    private typealias Change = TreeComparison.Change

    private func summary(
        _ tree: FileTree, _ earlier: FileTree, in folder: NodeID = .root, metric: SizeMetric = .allocated,
        opensPackages: Bool = true, limit: Int = 100
    ) throws -> TreeComparison.Summary {
        try #require(TreeComparison(of: tree, with: earlier))
            .summary(of: tree, in: folder, metric: metric, opensPackages: opensPackages, limit: limit)
    }

    /// For example "larger /scan/film.mov 200".
    private func text(
        _ summary: TreeComparison.Summary, _ tree: FileTree, _ earlier: FileTree
    ) -> [String] {
        summary.items.map { item in
            switch item.id {
            case .current(let id): "\(item.change) \(tree.path(of: id)) \(item.difference)"
            case .earlier(let id): "\(item.change) \(earlier.path(of: id)) \(item.difference)"
            }
        }
    }

    private func total(_ change: Change, in summary: TreeComparison.Summary) -> [Int64] {
        summary.totals.filter { $0.change == change }.flatMap { [$0.bytes, Int64($0.files)] }
    }

    @Test func whatHasChanged() throws {
        let earlier = FileTree([
            .file("same.txt", 50), .file("log.txt", 100), .file("disk.img", 9_000),
            .folder("Downloads", [.file("old.dmg", 4_000), .file("kept.zip", 30)]),
            .folder("Trip", [.file("1.jpg", 300), .file("2.jpg", 200)]),
        ])
        let tree = FileTree([
            .file("same.txt", 50), .file("log.txt", 700), .file("disk.img", 8_000),
            .folder("Downloads", [.file("kept.zip", 30)]),
            .folder("Films", [.file("a.mov", 5_000), .folder("more", [.file("b.mov", 1_000)])]),
        ])
        let comparison = try #require(TreeComparison(of: tree, with: earlier))
        func change(_ path: String) throws -> Change { comparison.change(of: try tree.id(path), in: tree, .allocated) }
        #expect(try change("same.txt") == .same)
        #expect(try change("log.txt") == .larger)
        #expect(try change("disk.img") == .smaller)
        #expect(try change("Downloads") == .smaller)
        #expect(try change("Films") == .new)
        #expect(try change("Films/more/b.mov") == .new)
        #expect(comparison.earlierSize(of: try tree.id("log.txt"), .allocated) == 100)
        #expect(comparison.earlierSize(of: try tree.id("Films"), .allocated) == 0)

        let result = try summary(tree, earlier)
        #expect(text(result, tree, earlier) == [
            "new /scan/Films 6000", "gone /scan/Downloads/old.dmg -4000", "smaller /scan/disk.img -1000",
            "larger /scan/log.txt 600", "gone /scan/Trip -500",
        ])
        #expect(result.totals.map(\.change) == [.new, .larger, .smaller, .gone, .same])
        #expect(total(.new, in: result) == [6_000, 2])
        #expect(total(.gone, in: result) == [-4_500, 3])
        #expect(total(.same, in: result) == [80, 2])
        #expect(result.difference == tree[.root].allocated - earlier[.root].allocated)

        // In a new folder, everything in it is new.
        #expect(text(try summary(tree, earlier, in: try tree.id("Films")), tree, earlier) == [
            "new /scan/Films/a.mov 5000", "new /scan/Films/more 1000",
        ])
        #expect(text(try summary(tree, earlier, limit: 2), tree, earlier).count == 2)
        #expect(try summary(tree, tree).items.isEmpty)
        #expect(try summary(tree, tree).totals.map(\.change) == [.same])
    }

    @Test func closedPackagesAreOneItem() throws {
        let earlier = FileTree([.folder("Tool.app", [.file("a", 100), .file("b", 50), .file("old", 30)])])
        let tree = FileTree([
            .folder("Tool.app", [.file("a", 400), .file("b", 50), .file("new", 20)]), .folder("New.app", [.file("c", 5)]),
        ])
        let closed = try summary(tree, earlier, opensPackages: false)
        #expect(text(closed, tree, earlier) == ["larger /scan/Tool.app 290", "new /scan/New.app 5"])
        #expect(closed.totals.map(\.files) == [1, 1])
        let open = try summary(tree, earlier)
        #expect(text(open, tree, earlier) == [
            "larger /scan/Tool.app/a 300", "gone /scan/Tool.app/old -30", "new /scan/Tool.app/new 20",
            "new /scan/New.app 5",
        ])
        #expect(open.difference == closed.difference)
        let inside = try summary(tree, earlier, in: try tree.id("Tool.app"), opensPackages: false)
        #expect(inside.totals == [.init(change: .larger, bytes: 290, files: 1)])
    }

    @Test func aFolderInPlaceOfAFileIsNew() throws {
        let earlier = FileTree([.file("thing", 100), .folder("other", [.file("x", 7)])])
        let tree = FileTree([.folder("thing", [.file("y", 100)]), .file("other", 7)])
        #expect(Set(text(try summary(tree, earlier), tree, earlier)) == [
            "new /scan/thing 100", "gone /scan/thing -100", "new /scan/other 7", "gone /scan/other -7",
        ])
    }

    /// Someone may have got permission to look into a folder since. That doesn't make what's in it new.
    @Test func foldersThatCouldNotBeReadAreUnknown() throws {
        var earlier = FileTree([.folder("Mail", []), .folder("Music", [.file("a.mp3", 10)])])
        let tree = FileTree([.folder("Mail", [.file("letters", 9_000)]), .folder("Music", [.file("a.mp3", 10)])])
        earlier.nodes[try earlier.id("Mail").index].flags.insert(.unreadable)
        for (now, before) in [(tree, earlier), (earlier, tree)] {
            let comparison = try #require(TreeComparison(of: now, with: before))
            #expect(comparison.change(of: try now.id("Mail"), in: now, .allocated) == .unknown)
            let result = try summary(now, before)
            #expect(result.items.isEmpty)
            #expect(result.difference == 0)
            #expect(total(.same, in: result) == [10, 1])
        }
        #expect(total(.unknown, in: try summary(tree, earlier)) == [9_000, 1])
    }

    @Test func aScanOfAPartCanBeCompared() throws {
        let whole = FileTree(root: "/Users", [
            .folder("anna", [.folder("Movies", [.file("a.mov", 100)])]), .folder("ben", [.file("b.mov", 70)]),
        ])
        let part = FileTree(root: "/Users/anna/Movies", [.file("a.mov", 300)])
        let result = try summary(part, whole)
        #expect(text(result, part, whole) == ["larger /Users/anna/Movies/a.mov 200"])
        let other = try summary(whole, part)
        #expect(text(other, whole, part) == ["smaller /Users/anna/Movies/a.mov -200"])
        #expect(total(.unknown, in: other) == [70, 1])

        #expect(TreeComparison(of: whole, with: FileTree(root: "/Volumes/Stuff", [.file("a", 1)])) == nil)
        #expect(TreeComparison(of: part, with: FileTree(root: "/Users", [.folder("ben", [])])) == nil)
        // That was a file when the other scan was made.
        let file = FileTree(root: "/Users", [.folder("anna", [.file("Movies", 9)])])
        #expect(TreeComparison(of: part, with: file) == nil)
    }

    /// Snapshots and the like can grow as well, and no file shows that.
    @Test func hiddenSpaceCanGrow() throws {
        var (earlier, tree) = (FileTree([.file("a", 100)]), FileTree([.file("a", 130), .folder("b", [.file("c", 20)])]))
        #expect(try summary(tree, earlier).otherSpace == nil)
        earlier.setVolumeSpace(free: 500, other: 1_000)
        #expect(try summary(tree, earlier).otherSpace == nil)
        tree.setVolumeSpace(free: 300, other: 1_150)
        let result = try summary(tree, earlier)
        #expect(result.otherSpace == 150)
        #expect(result.difference == 500 - 300)
        #expect(text(result, tree, earlier) == ["larger /scan/a 30", "new /scan/b 20"])
        #expect(try summary(tree, earlier, metric: .logical).otherSpace == nil)
        #expect(try summary(tree, earlier, in: try tree.id("b")).otherSpace == nil)

        // What's new to a scan that may see more doesn't have to be new on the disk.
        earlier.nodes[try earlier.id("a").index].flags.formUnion([.directory, .unreadable])
        tree = FileTree([.folder("a", [.file("hidden before", 700)])])
        tree.setVolumeSpace(free: 480, other: 320)
        let other = try summary(tree, earlier)
        #expect(other.otherSpace == -680)
        #expect(other.difference == 700 - 680 - 100)
        #expect(other.items.isEmpty)
    }

    @Test func onlySomeOfItCanBeSummedUp() throws {
        let earlier = FileTree([.file("a", 100), .file("b", 90), .folder("c", [.file("d", 80), .file("e", 5)])])
        let tree = FileTree([.file("a", 300), .file("b", 10), .folder("f", [.file("g", 70), .file("h", 5)])])
        let comparison = try #require(TreeComparison(of: tree, with: earlier))
        let list = comparison.summary(
            of: tree, in: .root, metric: .allocated, opensPackages: true, limit: 9, listing: .gone)
        #expect(text(list, tree, earlier) == ["gone /scan/c -85"])
        #expect(list.totals.count == 4)

        let large = comparison.summary(of: tree, in: .root, metric: .allocated, opensPackages: true, limit: 9) { item in
            switch item {
            case .current(let id): tree[id].allocated >= 50
            case .earlier(let id): earlier[id].allocated >= 50
            }
        }
        #expect(text(large, tree, earlier) == ["larger /scan/a 200", "gone /scan/c -80", "new /scan/f 70"])
        #expect(large.totals.map(\.files) == [1, 1, 1])
        #expect(large.difference == 190)
    }

    @Test func nothingIsKnownWhileWaiting() throws {
        let tree = FileTree.random(seed: 3)
        let comparison = TreeComparison(waitingFor: tree)
        #expect(tree.allIDs.allSatisfy { comparison.change(of: $0, in: tree, .allocated) == .unknown })
        let summary = comparison.summary(of: tree, in: .root, metric: .allocated, opensPackages: true, limit: 9)
        #expect(summary.totals.map(\.change) == [.unknown])
        #expect(summary.difference == 0)
    }

    @Test func whatIsInTheTrashIsGone() throws {
        let earlier = FileTree([.file("a", 100), .folder("b", [.file("c", 50), .file("d", 20)])])
        var tree = earlier
        tree.removeExistingItem(try tree.id("a"))
        tree.removeExistingItem(try tree.id("b/c"))
        #expect(text(try summary(tree, earlier), tree, earlier) == ["gone /scan/a -100", "gone /scan/b/c -50"])
    }

    @Test func itemsThatWereAddedLaterAreUnknown() throws {
        var tree = FileTree([.folder("a", [.file("b", 100)])])
        let comparison = try #require(TreeComparison(of: tree, with: tree))
        tree.replaceContents(of: try tree.id("a"), with: FileTree(root: "/scan/a", [.file("b", 100), .file("c", 5)]))
        let id = try tree.id("a/c")
        #expect(comparison.change(of: id, in: tree, .allocated) == .unknown)
        #expect(comparison.earlierSize(of: id, .allocated) == nil)
    }

    /// Compares random trees in the simplest possible way: as lists of paths.
    @Test(arguments: 1...6) func agreesWithALookAtAllPaths(seed: UInt64) throws {
        let (earlier, tree) = (FileTree.random(seed: seed), FileTree.random(seed: seed).changed(seed: seed))
        for metric in SizeMetric.allCases {
            func sizes(_ tree: FileTree) -> [String: Int64] {
                let files = tree.allIDs.filter { !tree[$0].isDirectory }
                return Dictionary(uniqueKeysWithValues: files.map { (tree.path(of: $0), tree[$0].size(metric)) })
            }
            let (before, now) = (sizes(earlier), sizes(tree))
            var expected = Change.allCases.map { TreeComparison.Total(change: $0) }
            func add(_ change: Change, _ bytes: Int64) {
                expected[Int(change.rawValue)].bytes += bytes
                expected[Int(change.rawValue)].files += 1
            }
            for (path, size) in now {
                guard let old = before[path] else { add(.new, size); continue }
                if old == size { add(.same, size) } else { add(old < size ? .larger : .smaller, size - old) }
            }
            for (path, size) in before where now[path] == nil { add(.gone, -size) }

            let result = try summary(tree, earlier, metric: metric, limit: .max)
            #expect(result.totals == expected.filter { $0.files > 0 })
            #expect(result.totals.count == 5)
            #expect(result.difference == tree[.root].size(metric) - earlier[.root].size(metric))
            #expect(result.items.reduce(0) { $0 + $1.difference } == result.difference)
            let sizesOfItems = result.items.map { abs($0.difference) }
            #expect(sizesOfItems == sizesOfItems.sorted(by: >))
            // The sums of the folders inside are those of the whole.
            let parts = try tree.children(of: .root).map { try summary(tree, earlier, in: $0, metric: metric).difference }
            let goneAtTheTop = result.items.filter {
                if case .earlier(let id) = $0.id { earlier.parent(of: id) == .root } else { false }
            }
            #expect(parts.reduce(0, +) + goneAtTheTop.reduce(0) { $0 + $1.difference } == result.difference)
        }
    }
}

extension FileTree {
    /// The same tree after a while: some files have another size, some things are gone, and others are new.
    fileprivate func changed(seed: UInt64) -> FileTree {
        var generator = SeededGenerator(seed: seed &* 977)
        func contents(_ folder: NodeID) -> [Item] {
            var items: [Item] = children(of: folder).compactMap { id in
                let roll = Int.random(in: 0..<12, using: &generator)
                // Large folders stay, so that there's enough left to compare.
                if roll == 0, self[id].fileCount < 100 { return nil }
                if self[id].isDirectory { return .folder(name(of: id), contents(id)) }
                let size = self[id].allocated
                return .file(name(of: id), roll == 1 ? size * 2 + 1 : roll == 2 ? size / 3 : size)
            }
            if Int.random(in: 0..<5, using: &generator) == 0 { items.append(.file("added", 12_345)) }
            if Int.random(in: 0..<9, using: &generator) == 0 {
                items.append(.folder("added folder", [.file("x", 999), .folder("y", [.file("z", 1_000)])]))
            }
            return items
        }
        return FileTree(contents(.root))
    }
}
