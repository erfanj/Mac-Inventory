import Dispatch
import Foundation
import Synchronization
import Testing

@testable import InventoryCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@Suite struct ScannerTests {
    let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    private func scan(threads: Int? = nil, portably: Bool = false) throws -> ScanResult {
        let plan = threads.map(ThreadPlan.fixed) ?? .automatic()
        return try DiskScanner(path: folder.path, threadPlan: plan, alwaysReadsPortably: portably).runBlocking()
    }

    @Test func emptyFolder() throws {
        let result = try scan()
        #expect(result.tree[.root].allocated == 0)
        #expect(result.tree[.root].fileCount == 0)
        #expect(result.tree.children(of: .root).isEmpty)
        #expect(result.tree.folderCount == 1)
        #expect(result.issues.isEmpty)
    }

    @Test(arguments: [1, 2, 3])
    func matchesAPlainWalk(seed: UInt64) throws {
        try folder.makeRandomContents(seed: seed)
        let reference = ReferenceWalk(folder.path)
        let result = try scan()
        let tree = result.tree

        tree.checkInvariants()
        #expect(tree[.root].allocated == reference.allocated)
        #expect(tree[.root].logical == reference.logical)
        #expect(Int(tree[.root].fileCount) == reference.files.count)
        #expect(result.tree.folderCount == reference.folders.count)

        let ids = tree.allIDs
        #expect(Set(ids.filter { tree[$0].isDirectory }.map(tree.path)) == reference.folders)
        #expect(Set(ids.filter { !tree[$0].isDirectory }.map(tree.path)) == Set(reference.files.keys))
        let mismatches = ids.filter { id in
            let node = tree[id]
            guard !node.isDirectory, !node.flags.contains(.hardLink) else { return false }
            let expected = reference.files[tree.path(of: id)]
            return expected?.allocated != node.allocated || expected?.logical != node.logical
        }
        #expect(mismatches.isEmpty)
    }

    @Test func foldersCanBeLeftOut() throws {
        let folder = try TemporaryFolder()
        try folder.makeFile("VMs/disk.img", bytes: 50_000)
        try folder.makeFile("Work/VMs/disk.img", bytes: 40_000)
        try folder.makeFile("Work/Cafe\u{301}/menu", bytes: 30_000)
        try folder.makeFile("Work/notes", bytes: 20_000)
        let whole = try DiskScanner(path: folder.path).runBlocking().tree
        let root = DiskScanner.canonicalPath(folder.path)
        let leftOut = ["VMs", "Work/Caf\u{E9}", "missing", "Work/notes"].map { "\(root)/\($0)" } + ["/", root, "nothing"]
        for isPortable in [false, true] {
            let scanner = DiskScanner(
                path: folder.path, leavingOut: leftOut, threadPlan: .fixed(3), alwaysReadsPortably: isPortable)
            let result = try scanner.runBlocking()
            var tree = result.tree
            tree.checkInvariants()
            #expect(result.issues.isEmpty)
            #expect(tree[.root].logical == 60_000, "Only folders can be left out")
            for (path, isLeftOut) in [("VMs", true), ("Work/Cafe\u{301}", true), ("Work/VMs", false), ("Work", false)] {
                let node = tree[try tree.id(path)]
                #expect(node.flags.contains(.leftOut) == isLeftOut)
                #expect((node.logical == 0) == isLeftOut)
                #expect(tree.children(of: try tree.id(path)).isEmpty == isLeftOut)
            }
            for (path, isComplete) in [("VMs", false), ("Work", false), ("Work/VMs", true), ("Work/notes", true)] {
                #expect(tree.isComplete([try tree.id(path)]) == isComplete, "\(path)")
            }
            let folders = [try tree.id("Work/notes"), try tree.id("VMs"), try tree.id("Work/Cafe\u{301}")]
            #expect(tree.isComplete([]))
            #expect(!tree.isComplete(folders))
            _ = tree.remove([folders[1]])
            #expect(!tree.isComplete([.root]))
            _ = tree.remove([folders[2]])
            #expect(tree.isComplete([.root]), "What has been thrown away doesn't matter")
        }
        // Who scans such a folder wants to see what's in it.
        for path in ["VMs", "Work/VMs"] {
            let tree = try DiskScanner(path: folder.absolute(path), leavingOut: leftOut).runBlocking().tree
            #expect(tree[.root].logical == whole[try whole.id(path)].logical)
        }
        var tree = try DiskScanner(path: folder.path, leavingOut: leftOut).runBlocking().tree
        let again = try DiskScanner(path: folder.absolute("VMs"), leavingOut: leftOut).runBlocking().tree
        tree.replaceContents(of: try tree.id("VMs"), with: again)
        #expect(!tree[try tree.id("VMs")].flags.contains(.leftOut))
        #expect(tree[.root].logical == 110_000)
    }

    @Test func leavingOutEverythingOfADisk() {
        let folders = LeftOutFolders(["/Users/anna/VMs", "/Users/anna", "/opt", "/"], in: "/")
        func find(_ name: String, in folder: Int?) -> (position: Int, isLeftOut: Bool)? {
            guard let folder else { return nil }
            return Array(name.utf8).withUnsafeBufferPointer { folders.find($0, in: folder) }
        }
        let users = find("Users", in: folders.start)
        #expect(users?.isLeftOut == false)
        #expect(find("anna", in: users?.position)?.isLeftOut == true)
        #expect(find("opt", in: folders.start)?.isLeftOut == true)
        #expect(find("opt", in: users?.position) == nil)
        #expect(LeftOutFolders(["/Users/anna"], in: "/Users/ben").start == nil)
        #expect(LeftOutFolders(["/Users/anna"], in: "/Users/anna").start == nil)
        #expect(LeftOutFolders(["/Users/anna"], in: "/Users/anna/Movies").start == nil)
        #expect(LeftOutFolders([], in: "/").start == nil)
    }

    /// A file can have any length without using space for it. Together, these would have more than fits into a number.
    @Test func filesThatClaimToBeHuge() throws {
        #if os(Linux)
        // The usual place only allows 16 TB.
        let folder = try TemporaryFolder(in: URL(fileURLWithPath: "/dev/shm"))
        #else
        let folder = folder
        #endif
        // Not every disk allows the longest file that there can be.
        var length = Int64.max - 65_535
        for name in ["a", "b", "c/d", "c/e"] {
            try folder.makeFile(name)
            while truncate(folder.absolute(name), off_t(length)) != 0 {
                try #require(length > 1 << 50, "\(String(cString: strerror(errno)))")
                length -= length / 8
            }
        }
        print("The longest file here has \(length) bytes")
        try folder.makeFile("c/small", bytes: 10_000)
        let tree = try DiskScanner(path: folder.path, threadCount: 1).runBlocking().tree
        tree.checkInvariants()
        #expect(tree[.root].logical <= SizeLimit.total)
        #expect(tree[try tree.id("c/small")].logical == 10_000)
        let sizes = tree.largestFiles(in: .root, limit: 9, metric: .logical, opensPackages: true).map { tree[$0].logical }
        var expected = [Int64](repeating: length, count: 4)
        if length >= 1 << 60 { expected = [1 << 60, 1 << 36, 1 << 36, 1 << 36] }
        #expect(sizes == expected + [10_000])
        #expect(tree[.root].allocated < 1_000_000, "They don't use any space")
    }

    @Test func sumsAreNeverTooLarge() {
        let limit = SizeLimit()
        for size: Int64 in [0, 1, 4096, 1 << 36, 3_000_000_000_000] { #expect(limit.limited(size) == size) }
        #expect(limit.limited(-1) == 0)
        #expect(limit.limited(.min) == 0)
        let sums = Mutex([Int64]())
        DispatchQueue.concurrentPerform(iterations: 64) { thread in
            let sum = (1...1_000).reduce(Int64(0)) { $0 + limit.limited(Int64(thread) << 50 + Int64($1) << 40) }
            sums.withLock { $0.append(sum) }
        }
        let sum = sums.withLock { $0.reduce(0, +) }
        #expect(sum <= 1 << 60 + 64_000 << 36)
        #expect(sum >= 1 << 60 - 3_000_000_000_000)
        #expect(SizeLimit.total.addingReportingOverflow(2 * SizeLimit.disk).overflow == false)
    }

    @Test func threadCountDoesNotChangeTheResult() throws {
        try folder.makeRandomContents(seed: 9)
        let expected = try scan(threads: 1).tree.summary
        for threads in [2, 4, 8, 32] { #expect(try scan(threads: threads).tree.summary == expected) }
    }

    @Test func threadsCanComeAndGo() throws {
        let expected = try DiskScanner(path: "/usr", threadCount: 4).runBlocking().tree.summary
        let changes = Counter()
        // Goes from 1 thread to 5, 12, 8 and back to 1.
        let plan = ThreadPlan(start: 1, interval: .microseconds(100)) { count, _ in
            changes.value.add(1, ordering: .relaxed)
            return count * 5 % 13
        }
        // Usually, that happens many times during a scan. If the machine is busy with other tests, it can take several.
        repeat {
            let tree = try DiskScanner(path: "/usr", threadPlan: plan).runBlocking().tree
            tree.checkInvariants()
            #expect(tree.summary == expected)
        } while changes.value.load(ordering: .relaxed) < 12
    }

    @Test func moreThreadsWhileWaitingForTheDisk() {
        let plan = ThreadPlan.automatic(cores: 6)
        func count(after count: Int, busyCores: Double, readsPerSecond: Double) -> Int {
            plan.adjust(count, ThreadPlan.Load(busyCores: busyCores, readsPerSecond: readsPerSecond))
        }
        #expect(plan.start == 6)
        #expect(count(after: 6, busyCores: 5.9, readsPerSecond: 0) == 6)
        // Half of them wait for the disk, so twice as many keep all cores busy, and then it stays like that.
        #expect(count(after: 6, busyCores: 3, readsPerSecond: 20_000) == 12)
        #expect(count(after: 12, busyCores: 6, readsPerSecond: 40_000) == 12)
        // There's a limit.
        #expect(count(after: 12, busyCores: 2, readsPerSecond: 40_000) == 24)
        #expect(count(after: 24, busyCores: 0, readsPerSecond: 40_000) == 24)
        // The rest was read recently, so it's all in memory.
        #expect(count(after: 24, busyCores: 11, readsPerSecond: 0) == 6)
        // They wait, but not for the disk.
        #expect(count(after: 6, busyCores: 2, readsPerSecond: 100) == 6)
        // Some efficiency cores help out.
        #expect(count(after: 6, busyCores: 7, readsPerSecond: 20_000) == 6)
    }

    #if canImport(Darwin)
    @Test func bulkReaderAgreesWithPortableReader() throws {
        try folder.makeRandomContents(seed: 11)
        #expect(try scan().tree.summary == scan(portably: true).tree.summary)
    }

    @Test(arguments: ["/usr/lib", "/Library", "/System/Library/Frameworks"])
    func bulkReaderAgreesWithPortableReader(onSystemFolder path: String) throws {
        var differences: Set<String> = []
        // macOS sometimes writes to one of these files between the two scans, so there's more than one try.
        for _ in 1...10 {
            let bulk = try DiskScanner(path: path).runBlocking().tree.summary
            let portable =
                try DiskScanner(path: path, threadPlan: .automatic(), alwaysReadsPortably: true).runBlocking().tree.summary
            #expect(bulk.count > 100)
            if bulk == portable { return }
            differences = Set(bulk).symmetricDifference(portable)
        }
        Issue.record("The two readers disagree, for example about \(differences.sorted().prefix(10))")
    }

    @Test func firmlinksAreFollowed() throws {
        // /usr is on the sealed system volume, but /usr/local is really on the data volume.
        try #require(volume(of: "/usr") != volume(of: "/usr/local"), "This test needs /usr/local to be a firmlink")
        let tree = try DiskScanner(path: "/usr").runBlocking().tree
        let local = try #require(tree.node(atPath: "/usr/local"))
        #expect(!tree[local].flags.contains(.mountPoint))
        let expected = try FileManager.default.contentsOfDirectory(atPath: "/usr/local")
        #expect(Set(tree.children(of: local).map(tree.name)) == Set(expected))
    }
    #endif

    @Test func hardLinksCountOnce() throws {
        try folder.makeFile("b/deep/original.bin", bytes: 50_000)
        try folder.makeFolder("a")
        try folder.makeLink("a/copy.bin", to: "b/deep/original.bin")
        try folder.makeLink("b/copy.bin", to: "b/deep/original.bin")

        for threads in [1, 2, 8] {
            let tree = try scan(threads: threads).tree
            tree.checkInvariants()
            #expect(tree[.root].logical == 50_000)
            #expect(tree[.root].fileCount == 3)
            // The name that is least deep counts, and the first one alphabetically among those.
            #expect(tree[try tree.id("a/copy.bin")].logical == 50_000)
            #expect(tree[try tree.id("a/copy.bin")].flags.contains(.hardLink) == false)
            for other in ["b/copy.bin", "b/deep/original.bin"] {
                #expect(tree[try tree.id(other)].allocated == 0)
                #expect(tree[try tree.id(other)].flags.contains(.hardLink))
            }
        }
    }

    @Test func symbolicLinksAreNotFollowed() throws {
        try folder.makeFile("real/file.txt", bytes: 9_000)
        try #require(symlink(folder.path, folder.absolute("real/loop")) == 0)
        try #require(symlink("/nonexistent", folder.absolute("broken")) == 0)
        let tree = try scan().tree
        #expect(tree[.root].fileCount == 3)
        let loop = tree[try tree.id("real/loop")]
        #expect(loop.flags.contains(.symbolicLink))
        #expect(!loop.isDirectory)
        #expect(tree[try tree.id("broken")].flags.contains(.symbolicLink))
    }

    @Test func scanningThroughASymbolicLinkReportsRealPaths() throws {
        try folder.makeFile("real/file.txt", bytes: 10)
        try #require(symlink(folder.absolute("real"), folder.absolute("alias")) == 0)
        let tree = try DiskScanner(path: folder.absolute("alias")).runBlocking().tree
        #expect(tree.rootPath == folder.absolute("real"))
        #expect(tree.name(of: .root) == "real")
    }

    @Test(.enabled(if: geteuid() != 0, "An administrator can read everything"))
    func unreadableFoldersAreReported() throws {
        try folder.makeFile("secret/file.txt", bytes: 10)
        try folder.makeFile("open/file.txt", bytes: 10)
        chmod(folder.absolute("secret"), 0)
        let result = try scan()
        #expect(result.issues.map(\.path) == [folder.absolute("secret")])
        #expect(result.issues.first?.errorNumber == EACCES)
        #expect(result.issues.first?.isPrivacyRestriction == false)
        #expect(result.tree[try result.tree.id("secret")].flags.contains(.unreadable))
        #expect(!result.tree.isComplete([.root]))
        #expect(result.tree.isComplete([try result.tree.id("open")]))
        #expect(result.tree[.root].fileCount == 1)
    }

    /// Such a folder tells the names of what's in it, and nothing else.
    @Test(.enabled(if: geteuid() != 0, "An administrator can read everything"), arguments: [false, true])
    func foldersWithNothingButNamesAreReported(isPortable: Bool) throws {
        try folder.makeFile("names/file.txt", bytes: 10)
        try folder.makeFile("open/file.txt", bytes: 10)
        chmod(folder.absolute("names"), 0o444)
        let result = try scan(portably: isPortable)
        #expect(result.issues.map(\.path) == [folder.absolute("names")])
        #expect(result.issues.first?.errorNumber == EACCES)
        #expect(!result.tree.isComplete([.root]))
        #expect(result.tree[.root].fileCount == 1)
    }

    private func volume(of path: String) -> dev_t? {
        var info = stat()
        var flags = AT_SYMLINK_NOFOLLOW
        #if canImport(Darwin)
        flags |= AT_REALDEV  // Without this, the system and data volumes look like one.
        #endif
        return fstatat(AT_FDCWD, path, &info, flags) == 0 ? info.st_dev : nil
    }

    @Test func otherVolumesAreListedButNotEntered() throws {
        #if canImport(Darwin)
        let (parent, mount) = ("/System/Volumes", "/System/Volumes/Data")
        #else
        let (parent, mount) = ("/dev", "/dev/shm")
        #endif
        try #require(volume(of: parent) != volume(of: mount), "This test needs a mounted volume at \(mount)")
        let tree = try DiskScanner(path: parent).runBlocking().tree
        let id = try #require(tree.node(atPath: mount))
        #expect(tree[id].flags.contains(.mountPoint))
        #expect(tree[id].allocated == 0)
        #expect(tree.children(of: id).isEmpty)
    }

    @Test func problemsWithTheStartingPoint() throws {
        try folder.makeFile("file.txt", bytes: 1)
        #expect(throws: ScanError.cannotOpen(path: folder.absolute("missing"), errorNumber: ENOENT)) {
            try DiskScanner(path: folder.absolute("missing")).runBlocking()
        }
        #expect(throws: ScanError.cannotOpen(path: folder.absolute("file.txt"), errorNumber: ENOTDIR)) {
            try DiskScanner(path: folder.absolute("file.txt")).runBlocking()
        }
    }

    @Test func cancelling() async throws {
        let scanner = DiskScanner(path: "/usr")
        scanner.cancel()
        #expect(throws: ScanError.cancelled) { try scanner.runBlocking() }

        let task = Task { try await DiskScanner(path: "/usr", threadCount: 1).run() }
        task.cancel()
        await #expect(throws: ScanError.cancelled) { try await task.value }
    }

    /// A thread can wait forever for a server that's gone. The person who stops the scan shouldn't have to.
    @Test(.timeLimit(.minutes(5)))
    func cancellingWhileADiskDoesNotAnswer() async throws {
        let (isStuck, answer) = (Flag(), DispatchSemaphore(value: 0))
        let plan = ThreadPlan(start: 1, interval: .microseconds(100)) { count, _ in
            isStuck.isSet.store(true, ordering: .relaxed)
            answer.wait()
            return count
        }
        let task = Task { try await DiskScanner(path: "/usr", threadPlan: plan).run() }
        while !isStuck.isSet.load(ordering: .relaxed) { try await Task.sleep(for: .milliseconds(1)) }
        task.cancel()
        await #expect(throws: ScanError.cancelled) { try await task.value }
        answer.signal()
    }

    /// Otherwise, a disk couldn't be ejected after a scan.
    @Test(arguments: [false, true]) func nothingStaysOpen(portably: Bool) throws {
        try folder.makeRandomContents(seed: 4)
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY)
        #expect(openPaths().contains(folder.path))
        close(descriptor)

        _ = try scan(portably: portably)
        #expect(openPaths().filter { $0.hasPrefix(folder.path) } == [])

        // If the machine is busy with other tests, some of the scans are faster than the thread that stops them.
        var stopped = 0
        for _ in 0..<1_000 where stopped < 20 {
            let scanner = DiskScanner(path: folder.path, threadPlan: .fixed(4), alwaysReadsPortably: portably)
            let thread = Thread {
                while scanner.progress.folders < 20 {}
                scanner.cancel()
            }
            thread.start()
            do { _ = try scanner.runBlocking() } catch ScanError.cancelled { stopped += 1 }
            #expect(openPaths().filter { $0.hasPrefix(folder.path) } == [])
        }
        #expect(stopped == 20)
    }

    /// The paths of all files and folders that this process has open.
    private func openPaths() -> [String] {
        (0..<getdtablesize()).filter { fcntl($0, F_GETFD) != -1 }.compactMap { descriptor in
            #if canImport(Darwin)
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(descriptor, F_GETPATH, &path) == 0 else { return nil }
            return path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            #else
            return try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/fd/\(descriptor)")
            #endif
        }
    }

    @Test func pathsLongerThanTheSystemAllows() throws {
        // Every folder is opened relative to the one around it, so the length of the full path doesn't matter.
        let name = String(repeating: "x", count: 200)
        var descriptor = open(folder.path, O_RDONLY | O_DIRECTORY)
        for _ in 0..<40 {
            try #require(mkdirat(descriptor, name, 0o755) == 0)
            let next = openat(descriptor, name, O_RDONLY | O_DIRECTORY)
            try #require(next >= 0)
            close(descriptor)
            descriptor = next
        }
        let file = openat(descriptor, "bottom.txt", O_WRONLY | O_CREAT, 0o644)
        try #require(write(file, "hello", 5) == 5)
        close(file)
        close(descriptor)

        let result = try scan()
        #expect(result.tree.folderCount == 41)
        #expect(result.issues.isEmpty)
        #expect(result.tree[.root].logical == 5)
        let bottom = try #require(result.tree.allIDs.last)
        #expect(result.tree.path(of: bottom).utf8.count > 8_000)
    }

    @Test func folderWithManyItems() throws {
        let parent = open(folder.path, O_RDONLY | O_DIRECTORY)
        defer { close(parent) }
        for number in 0..<20_000 {
            let file = openat(parent, "file number \(number).txt", O_WRONLY | O_CREAT, 0o644)
            try #require(file >= 0)
            close(file)
        }
        let tree = try scan().tree
        #expect(tree[.root].fileCount == 20_000)
        #expect(Set(tree.children(of: .root).map(tree.name)).count == 20_000)
    }

    @Test func coloursComeFromTheLargestFile() throws {
        try folder.makeFile("Trip/Library.photoslibrary/video.mov", bytes: 500_000)
        try folder.makeFile("Trip/Library.photoslibrary/photo.heic", bytes: 90_000)
        try folder.makeFile("Trip/notes.txt", bytes: 10_000)
        try folder.makeFile("Music/Live/song.mp3", bytes: 200_000)
        let scanner = DiskScanner(path: folder.path)
        for tree in [try scanner.runBlocking().tree, scanner.preview()] {
            func category(_ path: String) throws -> FileCategory {
                tree.kinds[Int(tree[try tree.id(path)].tint)].category
            }
            #expect(try category("Music") == .audio)
            // A package looks like one file, so what's inside doesn't matter.
            #expect(try category("Trip/Library.photoslibrary") == .images)
            #expect(try category("Trip") == .images)
        }
    }

    @Test func previewsShowTheLargestItems() throws {
        for number in 0..<300 { try folder.makeFile("small \(number % 7)/\(number).txt", bytes: 100) }
        try folder.makeFile("big/movie.mov", bytes: 3_000_000)
        let scanner = DiskScanner(path: folder.path)
        #expect(scanner.preview().children(of: .root).isEmpty)
        let result = try scanner.runBlocking()

        let everything = scanner.preview(limit: 100_000)
        #expect(everything[.root].allocated == result.tree[.root].allocated)
        #expect(everything[.root].fileCount == result.tree[.root].fileCount)
        everything.checkInvariants()

        // The top level has 9 items, so there's room to open one folder. That has to be the largest.
        let few = scanner.preview(limit: 10)
        #expect(few.nodes.count == 10)
        #expect(few.node(atPath: folder.absolute("big/movie.mov")) != nil)
        #expect(scanner.progress.files == 301)
        #expect(scanner.progress.folders == 9)
    }

    @Test func previewsWhileScanning() async throws {
        let scanner = DiskScanner(path: "/usr", threadCount: 3)
        let flag = Flag()
        let scan = Task {
            defer { flag.isSet.store(true, ordering: .relaxed) }
            return try await scanner.run()
        }
        var last: Int64 = 0
        repeat {
            let tree = scanner.preview(limit: 3_000)
            #expect(tree[.root].allocated >= last)
            last = tree[.root].allocated
            for id in tree.allIDs { _ = tree.name(of: id) }
            _ = scanner.progress
            await Task.yield()
        } while !flag.isSet.load(ordering: .relaxed)
        let result = try await scan.value
        #expect(result.tree[.root].allocated >= last)
        #expect(scanner.preview(limit: 3_000)[.root].allocated == result.tree[.root].allocated)
    }

    private final class Flag: Sendable {
        let isSet = Atomic<Bool>(false)
    }

    private final class Counter: Sendable {
        let value = Atomic<Int>(0)
    }
}
