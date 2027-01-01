import Foundation
import Testing

@testable import InventoryCore

/// What happens to files with several names when a tree changes after its scan.
@Suite struct HardLinkTests {
    let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    private func scan(_ relative: String = "") throws -> FileTree {
        try DiskScanner(path: folder.absolute(relative)).runBlocking().tree
    }

    /// The names at which files with several names count, and how much.
    private func counted(in tree: FileTree) -> [String: Int64] {
        let ids = tree.allIDs.filter {
            tree[$0].flags.contains(.severalNames) && !tree[$0].flags.contains(.hardLink)
        }
        return Dictionary(uniqueKeysWithValues: ids.map { (tree.path(of: $0), tree[$0].logical) })
    }

    @Test func theNextNameTakesOver() throws {
        try folder.makeFile("b/deep/original.bin", bytes: 50_000)
        try folder.makeFolder("a")
        try folder.makeLink("a/copy.bin", to: "b/deep/original.bin")
        try folder.makeLink("b/copy.bin", to: "b/deep/original.bin")
        try folder.makeFile("b/other.bin", bytes: 9_000)
        let before = try scan()
        #expect(counted(in: before) == [folder.absolute("a/copy.bin"): 50_000])

        var tree = before
        var removed: [NodeID] = []
        for (gone, next) in [("a/copy.bin", "b/copy.bin"), ("b/copy.bin", "b/deep/original.bin")] {
            let id = try tree.id(gone)
            tree.removeExistingItem(id)
            removed.append(id)
            tree.checkInvariants(sorted: false)
            #expect(tree[.root].logical == 59_000)
            #expect(counted(in: tree) == [folder.absolute(next): 50_000])
        }
        #expect(tree[.root].fileCount == 2)
        // With the last name, the file is gone.
        let last = try tree.id("b/deep/original.bin")
        tree.removeExistingItem(last)
        #expect(tree[.root].logical == 9_000)

        for id in [last] + removed.reversed() {
            tree.restore(id)
            tree.checkInvariants(sorted: false)
            #expect(tree[.root].logical == 59_000)
            #expect(counted(in: tree).count == 1)
        }
        #expect(tree.summary == before.summary)
    }

    /// What's compared are whole paths, and a slash isn't the first of all characters.
    @Test(arguments: [("x", "x!"), ("x", "x0"), ("x/y", "x!/a"), ("b", "a/c")])
    func theNextNameIsTheSameAsInANewScan(first: String, second: String) throws {
        try folder.makeFile("counted.bin", bytes: 50_000)
        for name in [first, second] {
            try folder.makeFolder(name)
            try folder.makeLink("\(name)/link.bin", to: "counted.bin")
        }
        var tree = try scan()
        tree.removeExistingItem(try tree.id("counted.bin"))
        let trash = try TemporaryFolder()
        try #require(rename(folder.absolute("counted.bin"), trash.absolute("counted.bin")) == 0)
        #expect(counted(in: tree) == counted(in: try scan()))
    }

    /// Emptying the Trash doesn't free anything as long as a file has another name. So the Trash shouldn't look as if it did.
    @Test func namesInTheTrashComeLast() throws {
        try folder.makeFile(".Trash/a", bytes: 50_000)
        try folder.makeFile("far/away/.Trashes/501/a", bytes: 40_000)
        for name in [".Trash/Folder", "far/away/and/deep"] { try folder.makeFolder(name) }
        try folder.makeLink(".Trash/Folder/b", to: ".Trash/a")
        try folder.makeLink("far/away/and/deep/b", to: ".Trash/a")
        try folder.makeLink("far/away/c", to: "far/away/.Trashes/501/a")
        var tree = try scan()
        let (first, second) = (try tree.id("far/away/and"), try tree.id("far/away/c"))
        #expect(counted(in: tree) == [
            folder.absolute("far/away/and/deep/b"): 50_000, folder.absolute("far/away/c"): 40_000,
        ])
        #expect(tree[try tree.id(".Trash")].logical == 0)

        #expect(tree.remove([first, second]).count == 2)
        #expect(counted(in: tree) == [
            folder.absolute(".Trash/a"): 50_000, folder.absolute("far/away/.Trashes/501/a"): 40_000,
        ])
        tree.restore([first, second])
        #expect(tree[try tree.id(".Trash")].logical == 0)
        tree.checkInvariants(sorted: false)
    }

    @Test func namesThatDoNotCountLeaveTheTotalAlone() throws {
        try folder.makeFile("a.bin", bytes: 50_000)
        try folder.makeLink("b.bin", to: "a.bin")
        try folder.makeLink("c.bin", to: "a.bin")
        var tree = try scan()
        let (a, b, c) = (try tree.id("a.bin"), try tree.id("b.bin"), try tree.id("c.bin"))
        tree.removeExistingItem(b)
        #expect(counted(in: tree) == [folder.absolute("a.bin"): 50_000])
        tree.removeExistingItem(a)
        #expect(counted(in: tree) == [folder.absolute("c.bin"): 50_000])
        tree.removeExistingItem(c)
        #expect(tree[.root].logical == 0)
        // In another order than they were removed.
        for id in [b, a, c] {
            tree.restore(id)
            tree.checkInvariants(sorted: false)
            #expect(tree[.root].logical == 50_000)
        }
        #expect(counted(in: tree) == [folder.absolute("a.bin"): 50_000])
    }

    @Test func filesInARemovedFolderThatStayElsewhere() throws {
        for number in 1...3 { try folder.makeFile("a/\(number).bin", bytes: number * 10_000) }
        try folder.makeFolder("b/c")
        try folder.makeLink("b/c/one.bin", to: "a/1.bin")
        try folder.makeLink("a/two.bin", to: "a/2.bin")
        let before = try scan()
        var tree = before
        let a = try tree.id("a")
        tree.removeExistingItem(a)
        tree.checkInvariants(sorted: false)
        // The other two are only inside the folder.
        #expect(tree[.root].logical == 10_000)
        #expect(counted(in: tree) == [folder.absolute("b/c/one.bin"): 10_000])
        tree.restore(a)
        #expect(tree.summary == before.summary)
    }

    @Test func scanningAFolderAgainDoesNotCountTwice() throws {
        try folder.makeFile("a/one.bin", bytes: 50_000)
        try folder.makeFolder("b")
        try folder.makeLink("b/one.bin", to: "a/one.bin")
        try folder.makeFile("b/two.bin", bytes: 7_000)
        let before = try scan()
        // The file counts in the first folder, but each folder's own scan finds it, too.
        for name in ["a", "b", "b", "a"] {
            var tree = before
            tree.replaceContents(of: try tree.id(name), with: try scan(name))
            tree.checkInvariants(sorted: false)
            #expect(tree.summary.sorted() == before.summary.sorted(), "\(name)")
        }

        // By now, the file is larger.
        try folder.makeFile("new.bin", bytes: 60_000)
        try #require(rename(folder.absolute("new.bin"), folder.absolute("a/one.bin")) == 0)
        try #require(unlink(folder.absolute("b/one.bin")) == 0)
        try folder.makeLink("b/one.bin", to: "a/one.bin")
        var tree = before
        for name in ["b", "a"] { tree.replaceContents(of: try tree.id(name), with: try scan(name)) }
        #expect(tree[.root].logical == 67_000)
        #expect(counted(in: tree) == [folder.absolute("a/one.bin"): 60_000])
    }

    @Test func linksThatAreNewerThanTheScan() throws {
        try folder.makeFile("a/one.bin", bytes: 50_000)
        try folder.makeFolder("b")
        var tree = try scan()
        #expect(counted(in: tree).isEmpty)
        try folder.makeLink("b/one.bin", to: "a/one.bin")
        tree.replaceContents(of: try tree.id("b"), with: try scan("b"))
        tree.checkInvariants(sorted: false)
        #expect(tree[.root].logical == 50_000)
        #expect(tree.summary.sorted() == (try scan().summary.sorted()))
    }

    /// Does the same to a folder and to its tree. The tree always has to look like one from a new scan.
    @Test(arguments: 1...6)
    func editsAgreeWithANewScan(seed: UInt64) throws {
        var generator = SeededGenerator(seed: seed)
        let trash = try TemporaryFolder()
        var paths = [""]
        for number in 0..<25 {
            paths.append((paths.randomElement(using: &generator)! + "/folder \(number)"))
            try folder.makeFolder(paths.last!)
        }
        func addFile(_ number: Int, to parent: String) throws {
            try folder.makeFile("\(parent)/file \(number)", bytes: Int.random(in: 1..<90_000, using: &generator))
        }
        for number in 0..<40 { try addFile(number, to: paths.randomElement(using: &generator)!) }
        func relative(_ id: NodeID, _ tree: FileTree) -> String { String(tree.path(of: id).dropFirst(folder.path.count + 1)) }
        func addLinks(_ numbers: Range<Int>, to parent: String, from tree: FileTree) throws {
            let files = tree.allIDs.filter { !tree[$0].isDirectory }
            for number in numbers {
                guard let file = files.randomElement(using: &generator) else { return }
                try folder.makeLink("\(parent)/link \(number)", to: relative(file, tree))
            }
        }
        for step in 0..<4 {
            let tree = try scan()
            try addLinks(step * 20..<(step + 1) * 20, to: paths.randomElement(using: &generator)!, from: tree)
        }

        /// Everything but the dates of folders. They only change with a new scan.
        func contents(_ tree: FileTree) -> [String] {
            var tree = tree
            for id in tree.allIDs where tree[id].isDirectory { tree.nodes[id.index].modified = 0 }
            return tree.summary.sorted()
        }

        var tree = try scan()
        #expect(counted(in: tree).count > 10)
        /// Things that were moved to the Trash together, and can only be put back together.
        var removed: [[(id: NodeID, path: String, trashed: String)]] = []
        var moves = 0
        for step in 0..<60 {
            switch Int.random(in: 0..<10, using: &generator) {
            case 0..<4:
                let chosen = tree.allIDs.dropFirst().shuffled(using: &generator).prefix(Int.random(in: 1...3, using: &generator))
                let items = ItemGroup(Array(chosen), in: tree).items.enumerated().map { number, id in
                    (id: id, path: tree.path(of: id), trashed: trash.absolute("\(step) \(number)"))
                }
                for item in items { try #require(rename(item.path, item.trashed) == 0) }
                #expect(tree.remove(items.map(\.id)) == items.map(\.id))
                removed.append(items)
                moves += items.count
            case 4..<8:
                guard let last = removed.popLast() else { break }
                for item in last { try #require(rename(item.trashed, item.path) == 0) }
                tree.restore(last.map(\.id))
            default:
                // Something changes in a folder, and only that one is scanned again.
                let folders = tree.allIDs.dropFirst().filter { tree[$0].isDirectory }
                guard let id = folders.randomElement(using: &generator) else { break }
                let path = relative(id, tree)
                try addFile(1_000 + step, to: path)
                try addLinks(10_000 + step * 10..<10_003 + step * 10, to: path, from: tree)
                tree.replaceContents(of: id, with: try scan(path))
                // What's in the Trash may have been in this folder, so it can't be put back any more.
                removed = []
            }
            tree.checkInvariants(sorted: false)
            #expect(contents(tree) == contents(try scan()), "Step \(step)")
        }
        #expect(moves > 10)
    }
}
