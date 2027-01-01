import Foundation
import Testing

@testable import InventoryCore

@Suite struct TreeTests {
    let tree = FileTree([
        .folder("Users", [
            .folder("ada", [.file("movie.mov", 900), .file("photo.JPG", 50), .file("notes.txt", 7, logical: 3)]),
            .folder("bob", [.file("song.mp3", 40), .folder("Tool.app", [.file("Tool", 30), .file("icon.icns", 5)])]),
        ]),
        .file("swapfile", 100),
        .folder("empty", []),
    ])

    private func canRemove(_ id: NodeID, from tree: FileTree) -> Bool {
        var copy = tree
        return copy.remove(id)
    }

    @Test func namesAndPaths() throws {
        tree.checkInvariants()
        #expect(tree.path(of: .root) == "/scan")
        #expect(tree.name(of: .root) == "scan")
        let photo = try tree.id("Users/ada/photo.JPG")
        #expect(tree.name(of: photo) == "photo.JPG")
        #expect(tree.path(of: photo) == "/scan/Users/ada/photo.JPG")
        #expect(tree.url(of: photo) == URL(fileURLWithPath: "/scan/Users/ada/photo.JPG"))
        #expect(tree.ancestors(of: photo).map(tree.name) == ["scan", "Users", "ada"])
        #expect(tree.isInside(photo, try tree.id("Users")))
        #expect(tree.isInside(photo, photo))
        #expect(!tree.isInside(photo, try tree.id("Users/bob")))
    }

    @Test func pathsOnTheStartupVolume() throws {
        let tree = FileTree(root: "/", [.folder("Users", [.file("a", 1)])])
        #expect(tree.name(of: .root) == "/")
        #expect(tree.path(of: .root) == "/")
        let file = try #require(tree.node(atPath: "/Users/a"))
        #expect(tree.path(of: file) == "/Users/a")
        #expect(tree.node(atPath: "/") == .root)
    }

    @Test func lookingUpPaths() {
        #expect(tree.node(atPath: "/scan") == .root)
        #expect(tree.node(atPath: "/scan/") == .root)
        #expect(tree.node(atPath: "/scan/Users/") != nil)
        for missing in ["/scanner", "/scan/users", "/scan/Users/ada/movie", "/", "", "/scan/swapfile/x"] {
            #expect(tree.node(atPath: missing) == nil, "\(missing)")
        }
    }

    @Test func childrenAreSortedBySize() throws {
        #expect(tree.children(of: .root).map(tree.name) == ["Users", "swapfile", "empty"])
        #expect(tree.children(of: try tree.id("Users/ada")).map(tree.name) == ["movie.mov", "photo.JPG", "notes.txt"])
    }

    @Test func packages() throws {
        let app = try tree.id("Users/bob/Tool.app")
        #expect(tree[app].flags.contains(.package))
        #expect(tree.isExpandable(app, opensPackages: true))
        #expect(!tree.isExpandable(app, opensPackages: false))
        #expect(tree.isExpandable(try tree.id("Users"), opensPackages: false))
        #expect(!tree.isExpandable(try tree.id("empty"), opensPackages: true))
        #expect(!tree.isExpandable(try tree.id("swapfile"), opensPackages: true))
    }

    @Test func removingAndRestoring() throws {
        var changed = tree
        let ada = try tree.id("Users/ada")
        changed.removeExistingItem(ada)
        changed.checkInvariants(sorted: false)
        #expect(changed[.root].allocated == tree[.root].allocated - 957)
        #expect(changed[.root].logical == tree[.root].logical - 953)
        #expect(changed[.root].fileCount == tree[.root].fileCount - 3)
        #expect(changed.children(of: try tree.id("Users")).map(changed.name) == ["bob"])
        #expect(changed.node(atPath: "/scan/Users/ada") == nil)
        #expect(!canRemove(ada, from: changed), "Something can only be removed once")
        #expect(!canRemove(.root, from: changed))

        changed.restore(ada)
        changed.checkInvariants()
        #expect(changed[.root].allocated == tree[.root].allocated)
        #expect(changed[ada].allocated == 957)
        #expect(changed.children(of: ada).count == 3)
        changed.restore(ada)
        #expect(changed[.root].allocated == tree[.root].allocated, "Restoring twice has no effect")
    }

    @Test func replacingContents() throws {
        var changed = tree
        let users = try tree.id("Users")
        let bob = try tree.id("Users/bob")
        let swapfile = try tree.id("swapfile")
        let fresh = FileTree(
            root: "/scan/Users/bob",
            [.folder("Music", [.file("song.mp3", 40), .file("live.flac", 2_000)]), .file("new.xyzzy", 1)])
        changed.replaceContents(of: bob, with: fresh)

        changed.checkInvariants(sorted: false)
        #expect(changed[bob].allocated == 2_041)
        #expect(changed[.root].allocated == tree[.root].allocated - 75 + 2_041)
        #expect(changed.path(of: try changed.id("Users/bob/Music/live.flac")) == "/scan/Users/bob/Music/live.flac")
        #expect(changed.node(atPath: "/scan/Users/bob/song.mp3") == nil)
        // Items elsewhere are still the same ones.
        #expect(changed.name(of: users) == "Users")
        #expect(changed.name(of: swapfile) == "swapfile")
        // Kinds from both scans end up in one table.
        #expect(changed.kind(of: try changed.id("Users/bob/new.xyzzy")).fileExtension == "xyzzy")
        #expect(changed.kind(of: try changed.id("Users/bob/Music/live.flac")).category == .audio)
        #expect(changed.kind(of: try changed.id("Users/ada/movie.mov")).category == .video)
        for (number, kind) in changed.kinds.enumerated() { #expect(Int(kind.id) == number) }
        let song = changed.kind(of: try changed.id("Users/bob/Music/song.mp3"))
        #expect(changed.kinds.filter { $0.fileExtension == "mp3" } == [song])
    }

    @Test func replacingContentsWithNothing() throws {
        var changed = tree
        changed.replaceContents(of: try tree.id("Users/ada"), with: FileTree(root: "/scan/Users/ada", []))
        changed.checkInvariants(sorted: false)
        #expect(changed.children(of: try tree.id("Users/ada")).isEmpty)
        #expect(changed[.root].allocated == tree[.root].allocated - 957)
    }

    @Test func replacingContentsUpdatesColours() throws {
        var changed = tree
        func category(_ id: NodeID) -> FileCategory { changed.kinds[Int(changed[id].tint)].category }
        let (ada, app) = (try tree.id("Users/ada"), try tree.id("Users/bob/Tool.app"))
        #expect(category(ada) == .video)
        #expect(category(app) == .apps)
        for (id, path) in [(ada, "/scan/Users/ada"), (app, "/scan/Users/bob/Tool.app")] {
            changed.replaceContents(of: id, with: FileTree(root: path, [.file("song.flac", 80)]))
        }
        #expect(category(ada) == .audio)
        #expect(category(app) == .apps, "A package has a colour of its own")
    }

    /// Scanning a folder again leaves behind what was in it before. That can't go on forever.
    @Test func tidyingUp() throws {
        func contents(_ tree: FileTree) -> [String: String] {
            var (result, folders) = ([String: String](), [NodeID.root])
            while let id = folders.popLast() {
                let node = tree[id]
                result[tree.path(of: id)] = "\(node.allocated) \(node.logical) \(node.fileCount) \(node.modified) "
                    + "\(node.fileID) \(node.flags.rawValue) \(tree.kind(of: id).name)"
                folders += tree.children(of: id)
            }
            return result
        }
        var changed = tree
        for number in 0..<5 {
            let music = Item.folder("Music", [.file("song \(number).mp3", 40), .file("live.flac", 2_000)])
            changed.replaceContents(
                of: try changed.id("Users/bob"), with: FileTree(root: "/scan/Users/bob", [music, .file("new.xyzzy", 1)]))
            #expect(contents(changed).count + changed.leftovers == changed.nodes.count)
        }
        changed.setVolumeSpace(free: 5_000, other: 700)
        changed.removeExistingItem(try changed.id("Users/ada/movie.mov"))

        var tidy = changed.tidied()
        tidy.checkInvariants(sorted: false)
        #expect(contents(tidy) == contents(changed))
        #expect(tidy.nodes.count == contents(tidy).count)
        #expect(tidy.names.count == tidy.nodes.reduce(0) { $0 + Int($1.nameLength) })
        #expect(tidy.syntheticNodes.map { tidy[$0].allocated } == [5_000, 700])
        #expect(tidy.leftovers == 0)
        // It's as good as new.
        tidy.removeExistingItem(try tidy.id("Users/bob/Music/live.flac"))
        #expect(tidy[.root].allocated == changed[.root].allocated - 2_000)
    }

    @Test func whenToTidyUp() throws {
        let files = (0..<40_000).map { Item.file("\($0)", 1) }
        let folder = FileTree(root: "/scan/folder", files)
        var tree = FileTree([.folder("folder", files)])
        var answers: [Bool] = []
        for _ in 0..<4 {
            tree.replaceContents(of: try tree.id("folder"), with: folder)
            answers.append(tree.hasManyLeftovers)
            if tree.hasManyLeftovers { tree = tree.tidied() }
        }
        #expect(answers == [false, false, true, false])
        #expect(tree[.root].fileCount == 40_000)
    }

    @Test func volumeSpace() throws {
        var changed = tree
        changed.setVolumeSpace(free: 5_000, other: 700)
        changed.checkInvariants()
        #expect(changed[.root].allocated == tree[.root].allocated, "Free space isn't part of the total")
        #expect(changed.children(of: .root).count == 5)
        #expect(changed.syntheticNodes.map { changed[$0].allocated } == [5_000, 700])
        #expect(changed.syntheticNodes.map(changed.name) == ["Free space", "System & hidden space"])
        #expect(changed.path(of: try changed.id("Users/ada/movie.mov")) == "/scan/Users/ada/movie.mov")

        let before = changed.nodes.count
        changed.setVolumeSpace(free: 4_000, other: -1)
        #expect(changed.nodes.count == before)
        #expect(changed.syntheticNodes.map { changed[$0].allocated } == [4_000, 0])
        #expect(!canRemove(changed.syntheticNodes[0], from: changed))

        // Editing still works afterwards.
        _ = changed.remove(try changed.id("Users/ada"))
        changed.checkInvariants(sorted: false)
    }

    @Test func randomEditsKeepTotalsRight() {
        var generator = SeededGenerator(seed: 5)
        var tree = FileTree.random(seed: 5)
        tree.checkInvariants()
        let original = tree[.root].allocated
        // Things can also go from a folder that's in the Trash, and come back in any order. If something is thrown away with
        // the app and the folder around it in Finder, the folder may be gone first.
        let items = tree.allIDs.shuffled(using: &generator)
        var removed: [NodeID] = []
        for id in items.prefix(200) where tree.remove(id) { removed.append(id) }
        #expect(removed.contains { tree.ancestors(of: $0).contains { tree[$0].flags.contains(.removed) } })
        tree.checkInvariants(sorted: false)
        for id in removed.shuffled(using: &generator) {
            tree.restore(id)
            tree.checkInvariants(sorted: false)
        }
        tree.checkInvariants()
        #expect(tree[.root].allocated == original)
    }
}
