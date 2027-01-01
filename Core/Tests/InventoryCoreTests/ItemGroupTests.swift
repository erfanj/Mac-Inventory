import Foundation
import Testing

@testable import InventoryCore

/// Several items at once.
@Suite struct ItemGroupTests {
    let tree = FileTree([
        .folder("Users", [
            .folder("ada", [.file("movie.mov", 900, logical: 800), .file("photo.jpg", 50), .file("notes.txt", 7)]),
            .folder("bob", [.file("song.mp3", 40), .folder("Tool.app", [.file("Tool", 30), .file("icon.icns", 5)])]),
        ]),
        .file("swapfile", 100),
    ])

    private func group(_ names: String...) throws -> ItemGroup { ItemGroup(try names.map(tree.id), in: tree) }

    private func names(_ group: ItemGroup) -> [String] { group.items.map(tree.name) }

    @Test func itemsInsideOthersCountOnce() throws {
        let group = try group("Users/ada/movie.mov", "swapfile", "Users/ada", "Users/bob/Tool.app/Tool", "swapfile")
        #expect(names(group) == ["swapfile", "ada", "Tool"])
        #expect(group.allocated == 1_087)
        #expect(group.logical == 987)
        #expect(group.fileCount == 5)
        #expect(group.folder == .root)
        #expect(ItemGroup([.root, try tree.id("swapfile")], in: tree).items == [.root])
        #expect(ItemGroup([], in: tree) == ItemGroup())
    }

    @Test func theInnermostFolderAroundThem() throws {
        func folder(_ names: String...) throws -> String { tree.path(of: ItemGroup(try names.map(tree.id), in: tree).folder) }
        #expect(try folder("Users/ada/movie.mov") == "/scan/Users/ada")
        #expect(try folder("Users/ada/movie.mov", "Users/ada/notes.txt") == "/scan/Users/ada")
        #expect(try folder("Users/ada/movie.mov", "Users/bob/Tool.app/Tool") == "/scan/Users")
        #expect(try folder("Users/bob/Tool.app/Tool", "Users/bob/song.mp3") == "/scan/Users/bob")
        #expect(try folder("Users/bob/Tool.app/Tool", "swapfile") == "/scan")
        #expect(tree.path(of: ItemGroup([.root], in: tree).folder) == "/scan")
    }

    @Test func whatIsInTheTrashIsLeftOut() throws {
        var changed = tree
        let (ada, movie, app) = (
            try tree.id("Users/ada"), try tree.id("Users/ada/movie.mov"), try tree.id("Users/bob/Tool.app")
        )
        #expect(changed.remove([ada]) == [ada])
        #expect(ItemGroup([ada, movie, app], in: changed).items == [app])
    }

    @Test func severalItemsAreRemovedAndRestoredTogether() throws {
        var changed = tree
        let ids = try group("Users/ada/photo.jpg", "Users/bob", "swapfile").items
        #expect(changed.remove(ids + [.root]) == ids, "The scanned folder itself stays")
        changed.checkInvariants(sorted: false)
        #expect(changed[.root].allocated == 907)
        #expect(changed.remove(ids).isEmpty)
        changed.restore(ids)
        changed.checkInvariants()
        #expect(changed.summary == tree.summary)
    }

    @Test(arguments: 1...4) func findingItemsInANewScan(seed: UInt64) {
        let old = FileTree.random(seed: seed)
        var new = FileTree.random(seed: seed)
        var generator = SeededGenerator(seed: seed)
        for id in new.allIDs.dropFirst().shuffled(using: &generator).prefix(40) { _ = new.remove(ItemGroup([id], in: new).items) }
        let ids = old.allIDs.shuffled(using: &generator)
        let found = new.counterparts(of: ids, from: old)
        #expect(found.count == ids.count)
        #expect(found.contains(nil) && found.contains(.root))
        #expect(found == ids.map { new.node(atPath: old.pathBytes(of: $0)) })

        let elsewhere = FileTree(root: "/other", [.file("a", 1)])
        #expect(elsewhere.counterparts(of: [.root], from: old) == [nil])
    }

    @Test func tilesOfSeveralItems() throws {
        func shown(_ names: [String], width: Int) throws -> [String] {
            let layout = TreemapLayout(tree: tree, root: .root, width: width, height: width)
            let ids = try names.map(tree.id)
            let cells = layout.cells(showing: ids, in: tree)
            #expect(Set(cells) == Set(ids.compactMap { layout.cell(showing: $0, in: tree) }))
            return cells.map { tree.name(of: layout.cells[$0].node) }
        }
        #expect(try shown(["Users/ada", "swapfile", "Users/ada/photo.jpg"], width: 300) == ["ada", "swapfile", "photo.jpg"])
        #expect(try shown([], width: 300).isEmpty)
        // The notes are too small to have a tile of their own.
        #expect(try shown(["Users/ada/notes.txt", "Users/ada", "swapfile"], width: 20) == ["ada", "swapfile"])
    }

    @Test func foldersAroundPaths() throws {
        func folder(_ paths: String...) -> String? {
            tree.folder(aroundPaths: paths.map { Array($0.utf8) }).map(tree.path(of:))
        }
        #expect(folder("/scan/Users/ada/movie.mov") == "/scan/Users/ada")
        #expect(folder("/scan/Users/ada/gone/deep/inside") == "/scan/Users/ada")
        #expect(folder("/scan/Users/ada/movie.mov/strange") == "/scan/Users/ada")
        #expect(folder("/scan/Users/ada/new", "/scan/Users/bob/Tool.app/new") == "/scan/Users")
        #expect(folder("/scan/new", "/scan/Users/ada/new") == "/scan")
        #expect(folder("/elsewhere/a", "/scan/Users/ada/new") == "/scan/Users/ada")
        #expect(folder("/elsewhere/a") == nil)
        #expect(folder("/scan") == nil)
        #expect(folder("") == nil)
        #expect(folder() == nil)

        let disk = FileTree(root: "/", [.folder("Users", [.file("a", 1)])])
        #expect(disk.folder(aroundPaths: [Array("/Users/b".utf8)]) == disk.node(atPath: "/Users"))
        #expect(disk.folder(aroundPaths: [Array("/b".utf8)]) == .root)
    }
}
