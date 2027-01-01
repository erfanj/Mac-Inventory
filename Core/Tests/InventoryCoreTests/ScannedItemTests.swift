import Foundation
import Testing

@testable import InventoryCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Whether an item is still the one that was scanned, and what becomes of it in the Trash.
@Suite struct ScannedItemTests {
    let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    private func scan() throws -> FileTree { try DiskScanner(path: folder.path).runBlocking().tree }

    /// Puts a new file in the place of another one, like most apps do when they save. The old one is still there while
    /// the new one is written, so the two can't have the same number.
    private func replaceFile(_ relative: String, bytes: Int, modified: Date? = nil) throws {
        try folder.makeFile("replacement", bytes: bytes)
        if let modified { try setDate(of: "replacement", modified) }
        try #require(rename(folder.absolute("replacement"), folder.absolute(relative)) == 0)
    }

    private func setDate(of relative: String, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: folder.absolute(relative))
    }

    @Test func itemsThatAreStillThere() throws {
        try folder.makeFile("folder/file.txt", bytes: 10)
        try folder.makeFile("folder/empty.txt")
        try folder.makeFolder("nothing")
        try #require(symlink("folder", folder.absolute("link")) == 0)
        try #require(symlink("nowhere", folder.absolute("broken link")) == 0)
        let tree = try scan()
        #expect(tree.allIDs.count == 7)
        for id in tree.allIDs { #expect(tree.scannedItem(id).status() == .same, "\(tree.path(of: id))") }

        // Something changes in them. They're still the same.
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath: folder.absolute("folder/file.txt")))
        try file.truncate(atOffset: 0)
        try file.write(contentsOf: Data("Something else".utf8))
        try file.close()
        try folder.makeFile("nothing/something.txt", bytes: 10)
        for id in tree.allIDs { #expect(tree.scannedItem(id).status() == .same, "\(tree.path(of: id))") }
    }

    @Test func itemsThatWereReplaced() throws {
        for name in ["file", "becomes a folder", "becomes a link"] { try folder.makeFile(name, bytes: 10) }
        for name in ["folder", "becomes a file"] { try folder.makeFile("\(name)/inside.txt", bytes: 10) }
        try #require(symlink("file", folder.absolute("link")) == 0)
        let tree = try scan()
        func status(_ relative: String) throws -> ScannedItem.Status { tree.scannedItem(try tree.id(relative)).status() }

        try replaceFile("file", bytes: 10)
        #expect(try status("file") == .replaced)
        for name in ["folder", "becomes a folder", "becomes a file", "becomes a link", "link"] {
            try #require(rename(folder.absolute(name), folder.absolute("old \(name)")) == 0)
            #expect(try status(name) == .missing)
        }
        #expect(try status("folder/inside.txt") == .missing)

        for name in ["folder", "becomes a folder"] { try folder.makeFile("\(name)/inside.txt", bytes: 10) }
        try folder.makeFile("becomes a file", bytes: 10)
        try #require(symlink("old becomes a link", folder.absolute("becomes a link")) == 0)
        try #require(symlink("file", folder.absolute("link")) == 0)
        for name in ["folder", "folder/inside.txt", "becomes a folder", "becomes a file", "becomes a link", "link"] {
            #expect(try status(name) == .replaced, "\(name)")
        }
        // The folder around it is a file now.
        #expect(try status("becomes a file/inside.txt") == .missing)

        // They're only somewhere else.
        for name in ["folder", "becomes a folder", "becomes a file", "becomes a link", "link"] {
            let item = tree.scannedItem(try tree.id(name))
            #expect(item.status(at: URL(fileURLWithPath: folder.absolute("old \(name)"))) == .same, "\(name)")
            #expect(item.status(at: URL(fileURLWithPath: folder.absolute("nowhere"))) == .missing)
        }
    }

    /// On USB sticks and memory cards, a file can get another number at any time, or that of a file that's gone.
    @Test func disksWithoutLastingNumbers() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for name in ["file", "folder/file"] {
            try folder.makeFile(name, bytes: 10)
            try setDate(of: name, date)
        }
        var tree = try scan()
        tree.volume.hasLastingNumbers = false
        for id in tree.allIDs where !tree[id].isDirectory { tree.nodes[id.index].fileID += 1_000 }
        for id in tree.allIDs { #expect(tree.scannedItem(id).status() == .same, "\(tree.path(of: id))") }

        let item = tree.scannedItem(try tree.id("file"))
        try replaceFile("file", bytes: 10, modified: date)
        #expect(item.status() == .same, "Nobody could tell the difference")
        try replaceFile("file", bytes: 11, modified: date)
        #expect(item.status() == .replaced)
        try replaceFile("file", bytes: 10, modified: date + 2)
        #expect(item.status() == .replaced)

        // The same number doesn't make it the same file.
        try folder.makeFile("folder/file", bytes: 20)
        let info = try #require(try? FileManager.default.attributesOfItem(atPath: folder.absolute("folder/file")))
        tree.nodes[try tree.id("folder/file").index].fileID = try #require(info[.systemFileNumber] as? UInt64)
        #expect(tree.scannedItem(try tree.id("folder/file")).status() == .replaced)
    }

    @Test func itemsThatCannotBeLookedUp() {
        let tree = FileTree(root: folder.path, [.file(String(repeating: "x", count: 300), 1)])
        #expect(tree.scannedItem(tree.children(of: .root)[0]).status() == .unknown(errorNumber: ENAMETOOLONG))
    }

    @Test func whatToScanAgain() throws {
        try folder.makeFile("a/b/c/file.txt", bytes: 10)
        let tree = try scan()
        let file = try tree.id("a/b/c/file.txt")
        #expect(tree.unchangedFolder(around: [file]) == (try tree.id("a/b/c")))
        try #require(rename(folder.absolute("a/b"), folder.absolute("a/moved")) == 0)
        #expect(tree.unchangedFolder(around: [file]) == (try tree.id("a")))
        try folder.makeFile("a/b/c/file.txt", bytes: 10)
        #expect(tree.unchangedFolder(around: [file]) == (try tree.id("a")))
        try #require(rename(folder.absolute("a"), folder.absolute("moved")) == 0)
        #expect(tree.unchangedFolder(around: [file]) == .root)
        try FileManager.default.removeItem(atPath: folder.path)
        #expect(tree.unchangedFolder(around: [file]) == .root)
    }

    /// The folder itself was replaced, and then scanned again. Now it's the same as in the last scan.
    @Test func foldersThatWereScannedAgain() throws {
        try folder.makeFile("a/file.txt", bytes: 10)
        var tree = try scan()
        let a = try tree.id("a")
        try #require(rename(folder.absolute("a"), folder.absolute("old")) == 0)
        try folder.makeFile("a/file.txt", bytes: 10)
        #expect(tree.scannedItem(a).status() == .replaced)
        tree.replaceContents(of: a, with: try DiskScanner(path: folder.absolute("a")).runBlocking().tree)
        for id in tree.allIDs { #expect(tree.scannedItem(id).status() == .same) }
    }

    /// Some disks have names that aren't valid Unicode. Two of them can look the same as text.
    @Test func unreadableNames() throws {
        let names: [[UInt8]] = [[0x61, 0xFF], [0x61, 0xFE], Array("a\u{FFFD}".utf8)]
        for (number, name) in names.enumerated() {
            let path = Array(folder.path.utf8) + [UInt8(ascii: "/")] + name + [0]
            let file = path.withUnsafeBufferPointer { path in
                path.withMemoryRebound(to: CChar.self) { open($0.baseAddress!, O_WRONLY | O_CREAT, 0o644) }
            }
            guard file >= 0 else { return }  // The usual Mac disks don't allow this.
            try #require(ftruncate(file, off_t(number + 1)) == 0)
            close(file)
        }
        var tree = try scan()
        #expect(Set(tree.children(of: .root).map(tree.name)).count == 1)
        for name in names {
            let id = try #require(tree.children(of: .root).first { tree.pathBytes(of: $0).suffix(name.count).elementsEqual(name) })
            #expect(tree.node(atPath: tree.pathBytes(of: id)) == id)
            // If the URL leads to another item, that must not go unnoticed.
            let item = tree.scannedItem(id)
            let path = item.url.withUnsafeFileSystemRepresentation { Array(String(cString: $0!).utf8) }
            let isExact = item.url.withUnsafeFileSystemRepresentation { strlen($0!) } == item.path.count && path == item.path
            #expect((item.status() == .same) == isExact)
            tree.removeExistingItem(id)
        }
        #expect(tree[.root].logical == 0)
    }

    @Test func whatCanBeMovedToTheTrash() {
        var tree = FileTree([.folder("folder", [.file("a", 4)]), .file("b", 3), .file("c", 2), .file("d", 1)])
        tree.setVolumeSpace(free: 10, other: 10)
        let items = tree.allIDs.filter { !tree[$0].flags.contains(.synthetic) }
        #expect(items.count == 6)
        #expect(!tree.canMoveToTrash(.root))
        for id in items.dropFirst() { #expect(tree.canMoveToTrash(id)) }
        for id in tree.syntheticNodes { #expect(!tree.canMoveToTrash(id)) }

        let id = items.last!
        for flag in [NodeFlags.systemProtected, .mountPoint, .removed] {
            tree.nodes[id.index].flags.insert(flag)
            #expect(!tree.canMoveToTrash(id))
            tree.nodes[id.index].flags.remove(flag)
        }
        #expect(tree.canMoveToTrash(id))

        // Nothing on a disk that can't be changed, except on the startup disk. There, only what's part of macOS.
        for (volume, expected) in [
            (ScannedVolume(isReadOnly: true), false), (ScannedVolume(isLocal: false), false),
            (ScannedVolume(isReadOnly: true, isStartupVolume: true), true),
        ] {
            tree.volume = volume
            #expect(tree.canMoveToTrash(id) == expected)
        }
        #expect(tree.volume.isSealed(0x0FFF_FFFF_0000_0015))
        #expect(!tree.volume.isSealed(0x2_249C))
        #expect(!ScannedVolume(isReadOnly: true).isSealed(0x0FFF_FFFF_0000_0015))
    }

    @Test func whatDeletingFrees() throws {
        try folder.makeFile("a/original.bin", bytes: 40_000)
        try folder.makeFile("a/alone.bin", bytes: 90_000)
        try folder.makeFolder("b")
        try folder.makeLink("b/link.bin", to: "a/original.bin")
        var tree = try scan()
        func freed(_ relative: String) throws -> Int64? { ReclaimableSpace().measure([try tree.id(relative)], in: tree) }
        let (whole, alone) = (tree[.root].allocated, tree[try tree.id("a/alone.bin")].allocated)
        #expect(whole > alone)
        #expect(ReclaimableSpace().measure([.root], in: tree) == whole)
        #expect(try freed("a") == alone, "The other file also has a name in the other folder")
        #expect(try freed("a/original.bin") == 0)
        #expect(try freed("b") == 0)
        #expect(ReclaimableSpace().measure([.root], in: tree, within: .zero) == nil, "There's no time for that")

        // With one name in the Trash, the other one is the last.
        tree.removeExistingItem(try tree.id("a/original.bin"))
        #expect(try freed("b") == whole - alone)
        #expect(try freed("a") == alone)
        // Now there's another one that the scan doesn't know.
        try folder.makeLink("new.bin", to: "b/link.bin")
        #expect(try freed("b") == 0)
        // Files that are already gone don't stand in the way.
        try #require(unlink(folder.absolute("a/alone.bin")) == 0)
        #if canImport(Darwin)
        #expect(try freed("a") == 0)
        #endif
    }

    @Test func noFileIsAskedAboutTwice() throws {
        for number in 1...3 { try folder.makeFile("a/\(number).bin", bytes: number * 10_000) }
        for number in 1...2 { try folder.makeFile("b/c/\(number).bin", bytes: number * 20_000) }
        try folder.makeFile("b/empty")
        var tree = try scan()
        let (whole, a, b) = (tree[.root].allocated, try tree.id("a"), try tree.id("b"))
        let space = ReclaimableSpace()
        #expect(space.measure([b], in: tree) == tree[b].allocated)
        #expect(space.askedFiles == 2, "An empty file has nothing to free")
        #expect(space.unknownFiles(in: [a, b], of: tree) == 3)
        #expect(space.measure([a, b], in: tree) == whole)
        #expect(space.askedFiles == 5)
        #expect(space.unknownFiles(in: [.root], of: tree) == 0)
        #expect(space.measure([.root], in: tree, within: .zero) == whole, "Now it doesn't take any time")

        // To the Trash and back.
        let size = tree[b].allocated
        tree.removeExistingItem(b)
        #expect(space.measure([.root], in: tree) == whole - size)
        tree.restore(b)
        #expect(space.measure([.root], in: tree) == whole)
        #expect(space.askedFiles == 5)

        // Only what was scanned again is new.
        try folder.makeFile("a/4.bin", bytes: 40_000)
        tree.replaceContents(of: a, with: try DiskScanner(path: folder.absolute("a")).runBlocking().tree)
        #expect(space.unknownFiles(in: [.root], of: tree) == 4)
        #expect(space.measure([.root], in: tree) == tree[.root].allocated)
        #expect(space.askedFiles == 9)

        // Where files can't share anything, there's nothing to ask about.
        tree.volume.sharesData = false
        let other = ReclaimableSpace()
        #expect(other.unknownFiles(in: [.root], of: tree) == 0)
        #expect(other.measure([.root], in: tree, within: .zero) == tree[.root].allocated)
        #expect(other.askedFiles == 0)
    }
}
