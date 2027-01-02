import Foundation
import Synchronization
import Testing

@testable import InventoryCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@Suite struct ReclaimableSpaceTests {
    let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    private func scan() throws -> FileTree { try DiskScanner(path: folder.path).runBlocking().tree }

    @Test func whatDeletingFrees() throws {
        try folder.makeFile("a/original.bin", bytes: 40_000)
        try folder.makeFile("a/alone.bin", bytes: 90_000)
        try folder.makeFolder("b")
        try folder.makeLink("b/link.bin", to: "a/original.bin")
        var tree = try scan()
        func freed(_ relative: String) throws -> Int64? {
            ReclaimableSpace().measure([try tree.id(relative)], in: tree)?.bytes
        }
        let (whole, alone) = (tree[.root].allocated, tree[try tree.id("a/alone.bin")].allocated)
        #expect(whole > alone)
        #expect(ReclaimableSpace().measure([.root], in: tree)?.bytes == whole)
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
        #expect(try freed("a") == 0)
    }

    @Test func noFileIsAskedAboutTwice() throws {
        for number in 1...3 { try folder.makeFile("a/\(number).bin", bytes: number * 10_000) }
        for number in 1...2 { try folder.makeFile("b/c/\(number).bin", bytes: number * 20_000) }
        try folder.makeFile("b/empty")
        var tree = try scan()
        let (whole, a, b) = (tree[.root].allocated, try tree.id("a"), try tree.id("b"))
        let space = ReclaimableSpace()
        #expect(space.measure([b], in: tree)?.bytes == tree[b].allocated)
        #expect(space.askedFiles == 2, "An empty file has nothing to free")
        #expect(space.unknownFiles(in: [a, b], of: tree) == 3)
        #expect(space.measure([a, b], in: tree)?.bytes == whole)
        #expect(space.askedFiles == 5)
        #expect(space.unknownFiles(in: [.root], of: tree) == 0)
        #expect(space.measure([.root], in: tree, within: .zero)?.bytes == whole, "Now it doesn't take any time")

        // To the Trash and back.
        let size = tree[b].allocated
        tree.removeExistingItem(b)
        #expect(space.measure([.root], in: tree)?.bytes == whole - size)
        tree.restore(b)
        #expect(space.measure([.root], in: tree)?.bytes == whole)
        #expect(space.askedFiles == 5)

        // Only what was scanned again is new.
        try folder.makeFile("a/4.bin", bytes: 40_000)
        tree.replaceContents(of: a, with: try DiskScanner(path: folder.absolute("a")).runBlocking().tree)
        #expect(space.unknownFiles(in: [.root], of: tree) == 4)
        #expect(space.measure([.root], in: tree)?.bytes == tree[.root].allocated)
        #expect(space.askedFiles == 9)

        // Where files can't share anything, there's nothing to ask about.
        tree.volume.sharesData = false
        let other = ReclaimableSpace()
        #expect(other.unknownFiles(in: [.root], of: tree) == 0)
        #expect(other.measure([.root], in: tree, within: .zero)?.bytes == tree[.root].allocated)
        #expect(other.askedFiles == 0)
    }

    // MARK: With a disk that only exists in the test

    /// Says what it's told to about some files. The others don't share anything.
    private func space(_ answers: [String: FileSharing]) -> ReclaimableSpace {
        ReclaimableSpace { path, allocated, _ in
            answers[URL(fileURLWithPath: String(cString: path)).lastPathComponent] ?? FileSharing(own: allocated)
        }
    }

    /// These are the answers of real disks, with macOS 15, 26 and 27.
    @Test func whatADiskSaysAboutAFile() {
        func file(_ size: Int64, exclusive: Int64, flags: UInt64, copies: Int?) -> FileSharing {
            FileSharing(allocated: size, exclusive: exclusive, flags: flags, copies: copies, copyID: 7)
        }
        #expect(file(7_380_992, exclusive: 7_380_992, flags: 2, copies: 1) == FileSharing(own: 7_380_992))
        let clone = FileSharing(own: 0, copies: 2, copyID: 7)
        #expect(file(7_380_992, exclusive: 0, flags: 67, copies: 2) == clone)
        #expect(file(7_380_992, exclusive: 0, flags: 67, copies: nil) == FileSharing(own: 0))
        // One of two copies was changed or deleted afterwards.
        #expect(file(1_003_520, exclusive: 303_104, flags: 3, copies: 1) == FileSharing(own: 303_104))
        #expect(file(1_003_520, exclusive: 1_003_520, flags: 3, copies: 1) == FileSharing(own: 1_003_520))
        // Compressed by macOS: alone, with a copy, and after that copy was deleted. Then a file with only a resource fork.
        // The disk doesn't tell whether they are in a snapshot, but they can be.
        #expect(file(507_904, exclusive: 0, flags: 0, copies: 0) == FileSharing(own: 507_904, held: 507_904))
        #expect(file(507_904, exclusive: 0, flags: 65, copies: 0) == FileSharing(own: 0))
        #expect(file(507_904, exclusive: 0, flags: 1, copies: 0) == FileSharing(own: 507_904, held: 507_904))
        #expect(file(303_104, exclusive: 0, flags: 0, copies: 0) == FileSharing(own: 303_104, held: 303_104))
        // A snapshot has all of it, or what was there before the file grew.
        #expect(file(1_003_520, exclusive: 0, flags: 2, copies: 1) == FileSharing(own: 1_003_520, held: 1_003_520))
        #expect(file(1_003_520, exclusive: 3_520, flags: 2, copies: 1) == FileSharing(own: 1_003_520, held: 1_000_000))
        #expect(file(1_003_520, exclusive: 0, flags: 67, copies: 2) == clone)
        #expect(file(1_003_520, exclusive: 0, flags: 3, copies: 1) == FileSharing(own: 0), "Or is it in a changed copy?")

        // A damaged disk can say anything.
        for exclusive in [Int64.min, -1, 4097, .max] {
            for (flags, copies) in [(UInt64(0), 1), (3, 1), (2, 0), (.max, 5)] {
                let answer = file(4096, exclusive: exclusive, flags: flags, copies: copies)
                #expect(0...4096 ~= answer.own && 0...4096 ~= answer.held, "\(exclusive) \(flags) \(copies)")
            }
        }
    }

    @Test func copiesFreeTheirSpaceTogether() throws {
        var tree = FileTree([
            .folder("Movies", [.file("film", 900), .file("draft", 200), .file("other", 50)]),
            .folder("Backup", [.file("film copy", 900), .file("draft copy", 200)]),
            .file("third film", 900),
        ])
        let film = FileSharing(own: 0, copies: 3, copyID: 1)
        let draft = FileSharing(own: 0, copies: 2, copyID: 2)
        let space = space([
            "film": film, "film copy": film, "third film": film, "draft": draft, "draft copy": draft,
        ])
        func freed(_ names: String...) throws -> Int64? {
            space.measure(try names.map { try tree.id($0) }, in: tree)?.bytes
        }
        #expect(try freed("Movies") == 50)
        #expect(try freed("Movies", "Backup") == 250, "The film is still there a third time")
        #expect(try freed("Movies", "Backup", "third film") == 1150)
        #expect(space.measure([.root], in: tree) == FreedSpace(bytes: 1150, held: 1100), "Snapshots can have copies, too")

        // What's in the Trash already goes together with the rest.
        let backup = try tree.id("Backup")
        tree.removeExistingItem(backup)
        #expect(try freed("Movies") == 250)
        #expect(try freed("Movies", "third film") == 1150)
        tree.removeExistingItem(try tree.id("third film"))
        #expect(try freed("Movies") == 1150)
        tree.restore(backup)
        #expect(try freed("Movies") == 50)

        // After another scan, what the earlier one has found doesn't count any more, even if it was in the Trash then.
        tree.removeExistingItem(backup)
        #expect(try freed("Movies") == 1150)
        tree.replaceContents(of: .root, with: FileTree([.folder("Movies", [.file("film", 900)]), .file("third film", 900)]))
        #expect(try freed("Movies") == 0)
        #expect(try freed("Movies", "third film") == 0)
    }

    /// After another look into the Trash, what was moved there is in the tree twice: where it was, and where it is now.
    @Test func nothingInTheTrashCountsTwice() async throws {
        let home = try TemporaryFolder()
        for name in ["a", "b", "c", ".Trash"] { try home.makeFolder(name) }
        try home.makeFile("a/three names", bytes: 40_000)
        for place in ["b", "c"] { try home.makeLink("\(place)/other name", to: "a/three names") }
        for name in ["a/film", "b/film copy", "c/third film"] { try home.makeFile(name, bytes: 90_000) }
        var tree = try DiskScanner(path: home.path).runBlocking().tree
        let film = FileSharing(own: 0, copies: 3, copyID: 1)
        let space = ReclaimableSpace { path, allocated, sharesData in
            let isCopy = String(cString: path).contains("film")
            return isCopy ? film : FileSharing(path: path, allocated: allocated, sharesData: sharesData)
        }
        func freed(_ names: String...) throws -> Int64? {
            space.measure(try names.map { try tree.id($0) }, in: tree)?.bytes
        }
        let (names, films) = (tree[try tree.id("a/three names")].allocated, tree[try tree.id("a/film")].allocated)

        // Someone throws away a name of the one file and a copy of the other. The app has asked about them before.
        #expect(try freed("a") == 0)
        for name in ["three names", "film"] {
            try #require(rename(home.absolute("a/\(name)"), home.absolute(".Trash/\(name)")) == 0)
        }
        let trash = home.absolute(".Trash")
        #expect(try freed("b") == 0)
        let changes = await TrashChanges.find(in: tree, trash: trash)
        #expect(changes.gone.count == 2)
        tree = changes.tree
        #expect(tree.node(atPath: trash + "/film") != nil)
        #expect(try freed("b") == 0, "There's one more of both")
        #expect(try freed(".Trash", "b") == 0)
        #expect(try freed("b", "c") == names + films)
        #expect(try freed(".Trash", "b", "c") == names + films)
        #expect(space.measure([.root], in: tree)?.bytes == names + films)
    }

    @Test func snapshotsHoldSomeOfIt() throws {
        let tree = FileTree([.folder("Old", [.file("a", 1_000), .file("b", 500)]), .file("new", 300)])
        let space = space(["a": FileSharing(own: 1_000, held: 1_000), "b": FileSharing(own: 500, held: 200)])
        #expect(space.measure([.root], in: tree) == FreedSpace(bytes: 1_800, held: 1_200))
        #expect(space.measure([try tree.id("new")], in: tree) == FreedSpace(bytes: 300))
        #expect(space.measure([try tree.id("Old")], in: tree) == FreedSpace(bytes: 1_500, held: 1_200), "From memory")
        #expect(space.askedFiles == 3)
    }

    @Test func aFewUnknownFilesDoNotMatter() throws {
        let tree = FileTree([.folder("fine", [.file("a", 990), .file("secret", 10)]), .folder("no", [.file("broken", 10)])])
        let space = ReclaimableSpace { path, allocated, _ in
            ["secret", "broken"].contains { String(cString: path).hasSuffix($0) } ? nil : FileSharing(own: allocated)
        }
        #expect(space.measure([try tree.id("fine")], in: tree) == FreedSpace(bytes: 990))
        #expect(space.measure([try tree.id("no")], in: tree) == nil)
        #expect(space.measure([], in: tree) == FreedSpace())
    }

    @Test func manyFilesAreAskedAboutAtTheSameTime() async throws {
        let tree = FileTree((0..<30).map { folder in
            .folder("\(folder)", (0..<100).map { .file("\(folder)-\($0)", Int64($0 + folder)) })
        })
        let asked = Mutex<[String: Int]>([:])
        let space = ReclaimableSpace { path, allocated, _ in
            asked.withLock { $0[String(cString: path), default: 0] += 1 }
            return FileSharing(own: allocated)
        }
        #expect(space.measure([.root], in: tree)?.bytes == tree[.root].allocated)
        // The very first file is empty, so there's nothing to ask about.
        #expect(asked.withLock { $0.count } == 2_999)
        #expect(asked.withLock { $0.values.allSatisfy { $0 == 1 } })
        #expect(space.askedFiles == 2_999)

        // Someone may not want to wait any longer. What's known by then stays known.
        let isCancelled = Mutex(false)
        let slow = ReclaimableSpace { _, allocated, _ in
            repeat { usleep(500) } while !isCancelled.withLock { $0 }
            return FileSharing(own: allocated)
        }
        let task = Task.detached { slow.measure([.root], in: tree) }
        task.cancel()
        isCancelled.withLock { $0 = true }
        #expect(await task.value == nil)
        let known = slow.askedFiles
        #expect(known < 2_999)
        #expect(slow.unknownFiles(in: [.root], of: tree) == 2_999 - known)
    }

    @Test(arguments: [
        ("com.apple.TimeMachine.2026-08-26-070849.local", Snapshot.Kind.local),
        // That's how the first ones were called.
        ("com.apple.TimeMachine.2018-10-17-094512", .local),
        ("com.apple.TimeMachine.2021-06-02-152057.backup", .backup),
        ("com.apple.os.update-0123456789ABCDEF", .other),
        ("com.example.backup", .other),
    ])
    func whatSnapshotsAreFor(name: String, kind: Snapshot.Kind) { #expect(Snapshot(name: name).kind == kind) }
}

#if canImport(Darwin)
/// How real disks answer, which is what the rest relies on. One after another, because a snapshot changes the answers.
@Suite(.serialized) struct SharedFileTests {
    let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    private func makeClone(_ relative: String, of existing: String) throws {
        try #require(clonefile(folder.absolute(existing), folder.absolute(relative), 0) == 0)
    }

    /// What would become free right now. Nothing is remembered between two calls.
    private func measure(_ names: String...) throws -> FreedSpace? {
        let tree = try DiskScanner(path: folder.path).runBlocking().tree
        return ReclaimableSpace().measure(try names.map { try tree.id($0) }, in: tree)
    }

    private func freed(_ names: String...) throws -> Int64? {
        let tree = try DiskScanner(path: folder.path).runBlocking().tree
        return ReclaimableSpace().measure(try names.map { try tree.id($0) }, in: tree)?.bytes
    }

    /// Writes into a file without replacing it.
    private func overwrite(_ relative: String, at offset: UInt64, bytes: Int) throws {
        let file = try FileHandle(forWritingTo: URL(filePath: folder.absolute(relative)))
        try file.seek(toOffset: offset)
        try file.write(contentsOf: Data(repeating: 7, count: bytes))
        try file.synchronize()
        try file.close()
    }

    @Test func copiesShareTheirData() throws {
        try folder.makeFile("original", bytes: 3_000_000)
        try folder.makeFile("separate", bytes: 1_000_000)
        let whole = try #require(try freed("original"))
        #expect(whole >= 3_000_000)

        try makeClone("clone", of: "original")
        #expect(try freed("original") == 0)
        #expect(try freed("original", "clone") == whole)
        try makeClone("another", of: "clone")
        #expect(try freed("original", "clone") == 0)
        #expect(try freed("original", "clone", "another") == whole)
        #expect(try #require(try freed("separate")) >= 1_000_000)

        // A changed copy needs space for what's different.
        try overwrite("another", at: 0, bytes: 500_000)
        let changed = try #require(try freed("another"))
        #expect((500_000..<1_000_000).contains(changed))
        #expect(try freed("original", "clone") == whole, "The changed one still has some of it, but the disk doesn't tell")
        try #require(unlink(folder.absolute("clone")) == 0)
        #expect(try freed("original") == changed, "Here it does")

        // The last one has it all to itself.
        try #require(unlink(folder.absolute("another")) == 0)
        #expect(try freed("original") == whole)
    }

    private static let isOnGitHub = ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil

    /// The disk says that these don't have any space to themselves. But they aren't shared with anything either.
    ///
    /// What comes with macOS is compressed, and a copy from the system's volume stays like that. Making one takes an
    /// administrator, so this only runs on GitHub's Macs.
    @Test(.enabled(if: isOnGitHub)) func compressedFilesAreTheirOwn() throws {
        try folder.makeFolder("packed")
        let copy = folder.absolute("packed/font.ttc")
        let script = "ditto /System/Library/Fonts/Menlo.ttc '\(copy)' && chown \(getuid()) '\(copy)'"
        let answer = try run("/usr/bin/sudo", ["-n", "/bin/sh", "-c", script])
        var info = stat()
        try #require(lstat(copy, &info) == 0, "\(answer)")
        try #require(info.st_flags & UInt32(UF_COMPRESSED) != 0)
        let size = Int64(info.st_blocks) * 512
        #expect(size > 0 && size < info.st_size, "\(size) of \(info.st_size)")
        #expect(try measure("packed") == FreedSpace(bytes: size, held: size))
        try makeClone("copy", of: "packed/font.ttc")
        #expect(try freed("packed") == 0)
        try #require(unlink(folder.absolute("copy")) == 0)
        #expect(try freed("packed") == size)
    }

    @Test func theStartupDiskHasASnapshotOfMacOS() throws {
        let snapshots = try #require(Snapshot.all(onDiskOf: "/System/Library"))
        #expect(snapshots.contains { $0.name.hasPrefix("com.apple.os.update-") })
        #expect(snapshots.allSatisfy { $0.kind == .other })
        #expect(Snapshot.all(onDiskOf: folder.path) != nil)
        #expect(Snapshot.all(onDiskOf: "/dev") == nil, "That isn't a disk")
        #expect(Snapshot.all(onDiskOf: folder.absolute("nothing here")) == nil)
    }

    /// Takes a snapshot of the startup disk, so this only runs on GitHub's Macs.
    @Test(.enabled(if: isOnGitHub)) func timeMachineKeepsWhatItHas() throws {
        for name in ["old", "growing"] { try folder.makeFile(name, bytes: 1_000_000) }
        let size = try #require(try freed("old"))
        #expect(try measure("old", "growing") == FreedSpace(bytes: 2 * size))
        sync()

        let before = Set(try #require(Snapshot.all(onDiskOf: folder.path)))
        var new: Set<Snapshot> = []
        let start = ContinuousClock.now
        while new.isEmpty {
            let answer = try run("/usr/bin/tmutil", ["localsnapshot"])
            new = Set(try #require(Snapshot.all(onDiskOf: folder.path))).subtracting(before)
            // macOS can be too busy for that.
            if new.isEmpty {
                try #require(start.duration(to: .now) < .seconds(60), "\(answer)")
                sleep(2)
            }
        }
        try #require(new.count == 1)
        let snapshot = try #require(new.first)
        defer {
            let date = snapshot.name.split(separator: ".").first { $0.hasPrefix("20") }
            _ = try? run("/usr/bin/tmutil", ["deletelocalsnapshots", String(date ?? "")])
        }
        #expect(snapshot.kind == .local)

        #expect(try measure("old") == FreedSpace(bytes: size, held: size))
        try overwrite("growing", at: 1_000_000, bytes: 500_000)
        let grown = try #require(try measure("growing"))
        #expect(grown.bytes >= 1_500_000)
        #expect((900_000...size).contains(grown.held))
        try folder.makeFile("new", bytes: 1_000_000)
        #expect(try measure("new") == FreedSpace(bytes: size))
    }
}
#endif
