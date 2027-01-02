#if canImport(Darwin)
import Darwin
import Foundation
import Testing

@testable import InventoryCore

/// Folders with several names. Time Machine has made its backups with them as long as it used disks with HFS+.
extension DiskTests {
    private func makeDisk() throws {
        try makeImage("one", format: "Journaled HFS+")
        try attach("one")
    }

    /// Gives a folder another name.
    private func makeFolderLink(_ relative: String, to existing: String) throws {
        let result = link(folder.absolute("disk/" + existing), folder.absolute("disk/" + relative))
        try #require(result == 0, "\(relative): \(String(cString: strerror(errno)))")
    }

    /// The sizes of all files that count, by their paths, and the other names of files and folders.
    private func contents(of tree: FileTree) -> (sizes: [String: Int64], otherNames: Set<String>) {
        var (sizes, otherNames) = ([String: Int64](), Set<String>())
        for id in tree.allIDs.dropFirst() {
            let (node, path) = (tree[id], String(tree.path(of: id).dropFirst(tree.rootPath.count + 1)))
            if node.flags.contains(.hardLink) {
                otherNames.insert(path)
                #expect(node.allocated == 0 && node.childCount == 0, "\(path)")
            } else if !node.isDirectory {
                sizes[path] = node.logical
            }
        }
        return (sizes, otherNames)
    }

    /// Scans each folder again and expects that nothing changes.
    private func scanFoldersAgain(in tree: FileTree, _ folders: some Sequence<NodeID>) throws {
        for id in folders {
            var again = tree
            again.replaceContents(of: id, with: try DiskScanner(id, of: tree).runBlocking().tree)
            again.checkInvariants(sorted: false)
            #expect(again.summary.sorted() == tree.summary.sorted(), "\(tree.path(of: id))")
        }
    }

    /// Three backups of a Mac. After the first one, a document was changed, another one was added, and a film was deleted.
    /// Nothing has changed since the second one.
    @Test func backups() throws {
        try makeDisk()
        let files = [("Films/Film", 100), ("Music/Album/Song", 20), ("Texts/Old", 1), ("Texts/Draft", 2)]
        for (name, pages) in files { try folder.makeFile("disk/Backups/1/Mac/" + name, bytes: pages * 4096) }
        for name in ["2/Mac/Texts", "3"] { try folder.makeFolder("disk/Backups/" + name) }
        try makeFolderLink("Backups/2/Mac/Music", to: "Backups/1/Mac/Music")
        try folder.makeLink("disk/Backups/2/Mac/Texts/Old", to: "disk/Backups/1/Mac/Texts/Old")
        for (name, pages) in [("Draft", 3), ("New", 7)] {
            try folder.makeFile("disk/Backups/2/Mac/Texts/" + name, bytes: pages * 4096)
        }
        try makeFolderLink("Backups/3/Mac", to: "Backups/2/Mac")

        let tree = try DiskScanner(path: folder.absolute("disk/Backups")).runBlocking().tree
        #expect(tree.volume.linksFolders)
        tree.checkInvariants()
        // The newest backup has everything that was on the Mac. The others only have what's gone since.
        let found = contents(of: tree)
        let pages: [String: Int64] = [
            "3/Mac/Music/Album/Song": 20, "3/Mac/Texts/Old": 1, "3/Mac/Texts/Draft": 3, "3/Mac/Texts/New": 7,
            "1/Mac/Films/Film": 100, "1/Mac/Texts/Draft": 2,
        ]
        #expect(found.sizes == pages.mapValues { $0 * 4096 })
        #expect(found.otherNames == ["2/Mac", "1/Mac/Music", "1/Mac/Texts/Old"])
        #expect(try tree[tree.id("3/Mac")].flags.contains(.severalNames))
        // macOS keeps the other names in folders that it hides.
        let disk = try DiskScanner(path: folder.absolute("disk")).runBlocking().tree
        #expect(try disk[disk.id("Backups")].logical == 133 * 4096)
        #expect(contents(of: disk).sizes.values.filter { $0 == 20 * 4096 }.count == 1)

        func freed(_ names: String...) throws -> Int64? {
            try ReclaimableSpace().measure(names.map(tree.id), in: tree).map { $0.bytes / 4096 }
        }
        #expect(try freed("1") == 102)
        #expect(try freed("2") == 0)
        #expect(try freed("3") == 0)
        #expect(try freed("1", "3") == 102)
        #expect(try freed("2", "3") == 10)
        #expect(try freed("1", "2", "3") == 133)
        #expect(try freed("3/Mac/Texts") == 10)

        try scanFoldersAgain(in: tree, tree.allIDs.filter { tree[$0].isDirectory && !tree[$0].flags.contains(.hardLink) })
        // Scanned on its own, a backup has everything in it. But it isn't all that would become free.
        let first = try DiskScanner(path: folder.absolute("disk/Backups/1")).runBlocking().tree
        #expect(first[.root].logical == 123 * 4096)
        #expect(ReclaimableSpace().measure([try first.id("Mac")], in: first)?.bytes == 102 * 4096)

        let details = SavedScan.Details(name: "Backups", date: .now, issues: [], space: nil)
        let saved = try SavedScan(bytes: SavedScan(tree: tree, details: details).bytes()).tree
        #expect(contents(of: saved) == found)
        #expect(saved.summary.count == tree.summary.count)
    }

    /// Something is left out under one name only. Under the others, it counts.
    @Test(arguments: ["3/Mac/Music", "3/Mac", "1/Mac/Music", "2/Mac/Music/Album"])
    func partsOfBackups(leftOut: String) throws {
        try makeDisk()
        try folder.makeFile("disk/Backups/1/Mac/Music/Album/Song", bytes: 20 * 4096)
        for name in ["2/Mac", "3"] { try folder.makeFolder("disk/Backups/" + name) }
        try makeFolderLink("Backups/2/Mac/Music", to: "Backups/1/Mac/Music")
        try makeFolderLink("Backups/3/Mac", to: "Backups/2/Mac")
        for _ in 0..<5 {
            let path = folder.absolute("disk/Backups")
            let tree = try DiskScanner(path: path, leavingOut: [path + "/" + leftOut]).runBlocking().tree
            tree.checkInvariants()
            #expect(tree[.root].logical == 20 * 4096)
            let id = try tree.id(leftOut)
            #expect(tree[id].flags.contains(.leftOut) && tree[id].logical == 0)
        }
    }

    @Test(arguments: [1, 2, 3, 4]) func randomFoldersWithSeveralNames(seed: UInt64) throws {
        try makeDisk()
        var generator = SeededGenerator(seed: seed)
        let links = Links(using: &generator)
        try links.make(in: folder, "disk/top", linkFolder: makeFolderLink)

        let expected = links.expectedContents
        let path = folder.absolute("disk/top")
        var tree = FileTree([])
        for threads in [1, 2, 3, 8, nil, nil] {
            tree = try DiskScanner(path: path, threadCount: threads).runBlocking().tree
            tree.checkInvariants()
            let found = contents(of: tree)
            #expect(found.sizes == expected.sizes)
            #expect(found.otherNames == expected.otherNames)
        }

        let all = Array(tree.allIDs.dropFirst())
        let folders = all.filter { tree[$0].isDirectory && !tree[$0].flags.contains(.hardLink) }
        try scanFoldersAgain(in: tree, folders.shuffled(using: &generator).prefix(15))

        let space = ReclaimableSpace()
        for count in 1...40 {
            let chosen = tree.outermost((0..<(count + 3) / 4).map { _ in all.randomElement(using: &generator)! })
            let paths = Set(chosen.map { String(tree.path(of: $0).dropFirst(path.utf8.count + 1)) })
            #expect(space.measure(chosen, in: tree)?.bytes == links.sizeOfWhatGoes(with: paths), "\(paths.sorted())")
        }
    }
}

/// Folders and files with several names, and what a scan should say about them. This goes through every path there is, which
/// would take far too long on a real disk.
private struct Links {
    enum Item: Hashable {
        case folder(Int)
        case file(Int)
    }

    /// What's in each folder. The first one contains all the others.
    private var folders: [[String: Item]] = [[:]]
    /// The size of each file.
    private var files: [Int] = []
    /// More names for folders. What's inside a folder gets them before the folder does.
    private var links: [(folder: Int, name: String, item: Item)] = []

    init(using generator: inout SeededGenerator) {
        func name() -> String { String((0..<2).map { _ in "abcdefgh".randomElement(using: &generator)! }) }
        var parents: [Set<Int>] = [[]]
        for number in 1..<40 {
            let parent = Int.random(in: 0..<number, using: &generator)
            folders.append([:])
            parents.append([parent])
            folders[parent]["\(name())\(number)"] = .folder(number)
        }
        for number in 0..<150 {
            files.append(Int.random(in: 1...9, using: &generator) * 4096)
            folders[Int.random(in: 0..<40, using: &generator)]["\(name())\(number).txt"] = .file(number)
        }
        for number in (2..<40).reversed() {
            for _ in 0..<Int.random(in: 0...2, using: &generator) {
                // No folder can be inside itself, and every name of a folder has to be in another one.
                let parent = Int.random(in: 0..<number, using: &generator)
                guard parents[number].insert(parent).inserted else { continue }
                links.append((parent, "\(name())\(number)", .folder(number)))
            }
        }
        for number in 0..<150 where Int.random(in: 0..<3, using: &generator) == 0 {
            let (folder, name) = (Int.random(in: 0..<40, using: &generator), "\(name())\(number).txt")
            if folders[folder][name] == nil { links.append((folder, name, .file(number))) }
        }
        for link in links { folders[link.folder][link.name] = link.item }
    }

    /// Makes all of it on a disk.
    func make(
        in place: TemporaryFolder, _ top: String, linkFolder: (_ name: String, _ existing: String) throws -> Void
    ) throws {
        let isLink = Set(links.map { "\($0.folder)/\($0.name)" })
        var paths: [Item: String] = [.folder(0): top]
        try place.makeFolder(top)
        for (number, contents) in folders.enumerated() {
            for (name, item) in contents where !isLink.contains("\(number)/\(name)") {
                let path = paths[.folder(number)]! + "/" + name
                paths[item] = path
                switch item {
                case .folder: try place.makeFolder(path)
                case .file(let file): try place.makeFile(path, bytes: files[file])
                }
            }
        }
        for case (let folder, let name, .file(let file)) in links {
            try place.makeLink(paths[.folder(folder)]! + "/" + name, to: paths[.file(file)]!)
        }
        for case (let folder, let name, .folder(let linked)) in links {
            let (new, existing) = (paths[.folder(folder)]! + "/" + name, paths[.folder(linked)]!)
            try linkFolder(String(new.dropFirst("disk/".count)), String(existing.dropFirst("disk/".count)))
        }
    }

    /// Every path that leads to something.
    private func paths() -> [Item: [[String]]] {
        var paths: [Item: [[String]]] = [:]
        var stack: [(folder: Int, path: [String])] = [(0, [])]
        while let (folder, path) = stack.popLast() {
            for (name, item) in folders[folder] {
                paths[item, default: []].append(path + [name])
                if case .folder(let next) = item { stack.append((next, path + [name])) }
            }
        }
        return paths
    }

    /// Where everything counts: inside as few folders as possible, and the last one of these.
    private var best: [Item: [String]] {
        paths().mapValues { paths in
            paths.min { $0.count != $1.count ? $0.count < $1.count : $1.lexicographicallyPrecedes($0) }!
        }
    }

    var expectedContents: (sizes: [String: Int64], otherNames: Set<String>) {
        var (sizes, otherNames) = ([String: Int64](), Set<String>())
        let best = best
        for (number, contents) in folders.enumerated() {
            let folder = number == 0 ? [] : best[.folder(number)]!
            for (name, item) in contents {
                let path = folder + [name]
                if best[item]! != path {
                    otherNames.insert(path.joined(separator: "/"))
                } else if case .file(let file) = item {
                    sizes[path.joined(separator: "/")] = Int64(files[file])
                }
            }
        }
        return (sizes, otherNames)
    }

    /// Deletes names, and adds up the files that no path leads to any more.
    func sizeOfWhatGoes(with names: Set<String>) -> Int64 {
        let best = best
        var left = self
        for (number, contents) in folders.enumerated() {
            let folder = number == 0 ? [] : best[.folder(number)]!
            for name in contents.keys where names.contains((folder + [name]).joined(separator: "/")) {
                left.folders[number][name] = nil
            }
        }
        let remaining = left.paths()
        return files.indices.reduce(0) { $0 + (remaining[.file($1)] == nil ? Int64(files[$1]) : 0) }
    }
}
#endif
