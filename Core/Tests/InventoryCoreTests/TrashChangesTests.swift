import Foundation
import Testing

@testable import InventoryCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The tree has to follow what happens in the Trash, whoever does it.
@Suite struct TrashChangesTests {
    let home: TemporaryFolder

    init() throws {
        home = try TemporaryFolder()
        try home.makeFolder(".Trash")
    }

    private var trash: String { home.absolute(".Trash") }

    private func scan(_ relative: String = "") throws -> FileTree {
        var tree = try DiskScanner(path: home.absolute(relative)).runBlocking().tree
        tree.markSpecialFolders(home: home.path)
        return tree
    }

    /// What Finder does.
    private func move(_ item: String, to place: String) throws {
        try #require(rename(home.absolute(item), home.absolute(place)) == 0, "\(item)")
    }

    /// Everything but the dates of folders, and which files had several names. Both only change with a new scan.
    private func contents(_ tree: FileTree) -> [String] {
        var tree = tree
        for id in tree.allIDs {
            if tree[id].isDirectory { tree.nodes[id.index].modified = 0 }
            tree.nodes[id.index].flags.remove(.severalNames)
        }
        return tree.summary.sorted()
    }

    /// Looks into the Trash, and makes sure that the tree looks like one from a new scan afterwards.
    private func update(_ tree: inout FileTree, _ comment: Comment? = nil) async throws -> TrashChanges {
        let changes = await TrashChanges.find(in: tree, trash: trash)
        tree = changes.tree
        tree.checkInvariants(sorted: false)
        let (updated, new) = (contents(tree), contents(try scan(String(tree.rootPath.dropFirst(home.path.count + 1)))))
        #expect(updated == new, comment)
        return changes
    }

    @Test func whatPeopleDoInFinder() async throws {
        try home.makeFile("Movies/Film.mov", bytes: 80_000)
        try home.makeFile("Movies/Draft.mov", bytes: 40_000)
        try home.makeFile("Notes/Letter.txt", bytes: 9_000)
        try home.makeFile(".Trash/Old/Archive.zip", bytes: 50_000)
        var tree = try scan()
        let (film, notes) = (try tree.id("Movies/Film.mov"), try tree.id("Notes"))
        let whole = tree[.root].allocated

        // Nothing has happened yet, so everything keeps its identifier.
        var changes = try await update(&tree)
        #expect(changes.isEmpty)

        // They throw something away. A name that's taken gets a number.
        try home.makeFile(".Trash/Film.mov", bytes: 10)
        try move("Movies/Film.mov", to: ".Trash/Film 2.mov")
        try move("Notes", to: ".Trash/Notes")
        changes = try await update(&tree)
        #expect(Set(changes.gone) == [film, notes])
        #expect(tree.node(atPath: trash + "/Notes/Letter.txt") != nil)
        #expect(tree[.root].allocated >= whole)

        // They put one of them back.
        try move(".Trash/Film 2.mov", to: "Movies/Film.mov")
        changes = try await update(&tree)
        #expect(changes.returned == [film] && changes.gone.isEmpty)
        #expect(tree.contains(film) && !tree.contains(notes))

        // They empty the Trash.
        try FileManager.default.removeItem(atPath: trash)
        try home.makeFolder(".Trash")
        changes = try await update(&tree)
        #expect(changes.gone.isEmpty && changes.returned.isEmpty)
        #expect(tree[try tree.id(".Trash")].fileCount == 0)
    }

    /// What's in the tree from before is only right if nobody has changed anything in the Trash.
    @Test func aFolderCanComeBackWithOtherThingsInIt() async throws {
        for name in ["a", "b", "c", "Inner/d"] { try home.makeFile("Movies/\(name)", bytes: 20_000) }
        var tree = try scan()
        let (movies, a, b) = (try tree.id("Movies"), try tree.id("Movies/a"), try tree.id("Movies/b"))

        try move("Movies", to: ".Trash/Movies")
        _ = try await update(&tree)
        try move(".Trash/Movies", to: "Movies")
        var changes = try await update(&tree)
        #expect(changes.returned == [movies])
        #expect(tree.contains(movies) && tree.contains(a), "Nothing has happened to it in there")

        try move("Movies/b", to: ".Trash/b")
        tree.removeExistingItem(b)
        #expect(!tree.contains(b) && tree.hasPlace(for: b))
        try move("Movies", to: ".Trash/Movies")
        tree.removeExistingItem(movies)
        try home.makeFile(".Trash/Movies/new", bytes: 70_000)
        try move(".Trash/Movies", to: "Movies")
        changes = try await update(&tree)
        #expect(changes.returned == [movies] && changes.scans.count == 2)
        #expect(tree.contains(movies) && !tree.contains(a))
        #expect(!tree.hasPlace(for: a) && !tree.hasPlace(for: b))
        #expect(tree[movies].fileCount == 4)
    }

    @Test func otherFoldersLoseWhatIsThrownAwayAsWell() async throws {
        for name in ["a", "b", "c"] { try home.makeFile("Movies/\(name)", bytes: 20_000) }
        var tree = try scan("Movies")
        try move("Movies/a", to: ".Trash/a")
        let changes = try await update(&tree)
        #expect(changes.scans.isEmpty, "The Trash isn't a part of this scan")
        #expect(changes.gone.count == 1)
        #expect(tree[.root].fileCount == 2)
        #expect(!changes.isEmpty)

        // Renamed or moved elsewhere isn't thrown away.
        try move("Movies/b", to: "b")
        #expect(await TrashChanges.find(in: tree, trash: trash).isEmpty)
    }

    @Test func nobodyKnowsWhatIsInALockedTrash() async throws {
        try #require(getuid() != 0 || chmod(trash, 0) == 0)
        try home.makeFile("Film.mov", bytes: 80_000)
        try home.makeFile("Draft.mov", bytes: 40_000)
        var tree = try scan()
        let film = try tree.id("Film.mov")
        // The app knows what it has moved itself.
        let place = try TemporaryFolder()
        try #require(rename(home.absolute("Film.mov"), place.absolute("Film.mov")) == 0)
        tree.removeExistingItem(film)
        #expect(await TrashChanges.find(in: tree, trash: trash + "/nowhere").isEmpty)
        // And it notices when that's back.
        try #require(rename(place.absolute("Film.mov"), home.absolute("Film.mov")) == 0)
        let changes = await TrashChanges.find(in: tree, trash: trash + "/nowhere")
        #expect(changes.returned == [film] && changes.scans.isEmpty && changes.gone.isEmpty)
        chmod(trash, 0o700)
    }

    @Test func anEjectedDiskIsNotThrownAway() async throws {
        for name in ["a", "b"] { try home.makeFile("Disk/\(name)", bytes: 20_000) }
        let tree = try scan("Disk")
        try move("Disk", to: "Somewhere else")
        try home.makeLink(".Trash/a", to: "Somewhere else/a")
        #expect(await TrashChanges.find(in: tree, trash: trash).isEmpty)
    }

    @Test func theTrashCanBeLeftOut() async throws {
        try home.makeFile("Film.mov", bytes: 80_000)
        try home.makeFile(".Trash/Old.zip", bytes: 80_000)
        var tree = try DiskScanner(path: home.path, leavingOut: [trash]).runBlocking().tree
        try move("Film.mov", to: ".Trash/Film.mov")
        let changes = await TrashChanges.find(in: tree, trash: trash)
        tree = changes.tree
        #expect(changes.scans.isEmpty && changes.gone.count == 1)
        #expect(tree[.root].fileCount == 0)
        #expect(tree[try tree.id(".Trash")].flags.contains(.leftOut))
    }

    /// Things go to the Trash with this app or with Finder, come back, and vanish when the Trash is emptied.
    @Test(arguments: 1...12 as ClosedRange<UInt64>) func theTreeAlwaysLooksLikeANewScan(seed: UInt64) async throws {
        var random = SeededGenerator(seed: seed)
        var folders = [""]
        for number in 0..<20 {
            folders.append(folders.randomElement(using: &random)! + "/folder \(number)")
            try home.makeFolder(folders.last!)
        }
        var files: [String] = []
        for number in 0..<60 {
            let path = folders.randomElement(using: &random)! + "/file \(number)"
            if number % 6 == 5 {
                try home.makeLink(path, to: files.randomElement(using: &random)!)
            } else {
                try home.makeFile(path, bytes: Int.random(in: 1..<90_000, using: &random))
            }
            files.append(path)
        }

        var tree = try scan()
        /// Where things in the Trash have been.
        var origins: [String: String] = [:]
        var (thrown, returned) = (0, 0)
        for step in 0..<40 {
            for turn in 0..<Int.random(in: 1...3, using: &random) {
                switch Int.random(in: 0..<10, using: &random) {
                case 0..<5:
                    let items = tree.allIDs.dropFirst().filter { !tree.isInTrash($0) }
                    guard let id = items.randomElement(using: &random) else { continue }
                    let (path, name) = (tree.path(of: id), "\(step) \(turn)")
                    // It can be gone already, with a folder around it. Nobody has told the tree yet.
                    guard rename(path, trash + "/" + name) == 0 else { continue }
                    origins[name] = path
                    thrown += 1
                    if Bool.random(using: &random) { tree.removeExistingItem(id) }
                case 5..<8:
                    guard let (name, path) = origins.sorted(by: { $0.key < $1.key }).randomElement(using: &random) else { continue }
                    // The folder around it may be in the Trash as well.
                    guard rename(trash + "/" + name, path) == 0 else { continue }
                    origins[name] = nil
                    returned += 1
                default:
                    // What's thrown away and deleted before anyone looks is the one thing that the Trash can't tell.
                    let known = origins.keys.filter { !$0.hasPrefix("\(step) ") }.sorted()
                    guard let name = known.randomElement(using: &random) else { continue }
                    try FileManager.default.removeItem(atPath: trash + "/" + name)
                    origins[name] = nil
                }
            }
            let changes = try await update(&tree, "Step \(step)")
            // A folder that's back is scanned again. What was thrown away from it before isn't known any more, like
            // everything that was in the Trash before the first scan.
            for (folder, _) in changes.scans where !tree.isInTrash(folder) {
                let path = tree.path(of: folder) + "/"
                origins = origins.filter { !$0.value.hasPrefix(path) }
            }
        }
        #expect(thrown > 10 && returned > 5)
    }
}
