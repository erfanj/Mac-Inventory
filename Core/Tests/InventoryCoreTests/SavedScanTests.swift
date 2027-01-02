import Dispatch
import Foundation
import Synchronization
import Testing

@testable import InventoryCore

#if canImport(Compression)
import Compression
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@Suite struct SavedScanTests {
    private let details = SavedScan.Details(name: "Stuff", date: Date(timeIntervalSince1970: 1_767_225_600))

    private func reopened(_ tree: FileTree) throws -> FileTree {
        try SavedScan(bytes: SavedScan(tree: tree, details: details).bytes()).tree
    }

    // MARK: Saving and reopening

    @Test func everythingIsStillThere() throws {
        let folder = try TemporaryFolder()
        try folder.makeRandomContents(seed: 5)
        try folder.makeFile("Tool.app/Contents/MacOS/Tool", bytes: 70_000)
        try folder.makeFile("data.js/not a package", bytes: 1)
        try folder.makeFolder("empty")
        let result = try DiskScanner(path: folder.path).runBlocking()
        let scan = SavedScan(
            tree: result.tree,
            details: .init(
                name: "Stuff", date: Date(timeIntervalSince1970: 1_767_225_600),
                issues: [ScanIssue(path: "/scan/sécret \"1\"", errorNumber: 13)]))
        let url = URL(fileURLWithPath: folder.absolute("Stuff.inventory"))
        #expect(!SavedScan.isSavedScan(url))
        try scan.write(to: url)
        #expect(SavedScan.isSavedScan(url))

        let again = try SavedScan(contentsOf: url)
        again.tree.checkInvariants()
        #expect(again.details == scan.details)
        #expect(again.tree.summary == scan.tree.summary)
        #expect(again.tree.rootPath == folder.path)
        #expect(again.tree.kinds == scan.tree.kinds)
        #expect(again.tree.nodes.map(\.fileID) == scan.tree.nodes.map(\.fileID))
        #expect(again.tree.nodes.map(\.tint) == scan.tree.nodes.map(\.tint))
        #expect(try again.bytes() == scan.bytes())
        // Nobody knows what's there by now.
        #expect(scan.tree.canMoveToTrash(try scan.tree.id("empty")))
        #expect(!again.tree.canMoveToTrash(try again.tree.id("empty")))
        #expect(ReclaimableSpace().measure([.root], in: again.tree) == nil)
    }

    @Test(arguments: 1...4) func anyTree(seed: UInt64) throws {
        let tree = FileTree.random(seed: seed)
        let again = try reopened(tree)
        again.checkInvariants()
        #expect(again.summary == tree.summary)
    }

    @Test func aSavedScanIsSmall() throws {
        let tree = FileTree.random(seed: 9, items: 20_000)
        let bytes = try SavedScan(tree: tree, details: details).bytes()
        #expect(bytes.count < tree.nodes.count * 15)
    }

    @Test func onlyWhatIsThereNowIsSaved() throws {
        var tree = FileTree([
            .folder("Movies", [.file("a.mov", 900), .file("b.mov", 600), .file("c.mov", 300)]),
            .folder("Music", [.file("d.mp3", 1_000)]), .file("e.zip", 950),
        ])
        tree.removeExistingItem(try tree.id("Movies/a.mov"))
        tree.replaceContents(of: try tree.id("Music"), with: FileTree(root: "/scan/Music", [.file("f.mp3", 20)]))
        tree.setVolumeSpace(free: 5_000, other: 70)
        let scan = SavedScan(
            tree: tree,
            details: .init(
                name: "Disk", date: .init(timeIntervalSince1970: 0),
                space: .init(capacity: 10_000, free: 5_000, available: 6_000)))
        let again = try SavedScan(bytes: scan.bytes())
        #expect(again.tree.allIDs.count == 9, "With two entries for the space that isn't used by files")
        again.tree.checkInvariants()
        let names = again.tree.children(of: .root).map(again.tree.name)
        #expect(names == ["e.zip", "Movies", "Music", "System & hidden space", "Free space"], "The largest comes first again")
        #expect(again.tree[.root].allocated == 1_870)
        #expect(again.tree.syntheticNodes.map { again.tree[$0].allocated } == [5_000, 3_130])
        #expect(again.tree.node(atPath: "/scan/Movies/a.mov") == nil)
        #expect(again.details.space == scan.details.space)
    }

    @Test func filesWithSeveralNames() throws {
        let folder = try TemporaryFolder()
        try folder.makeFile("a/original", bytes: 40_000)
        try folder.makeLink("a/second", to: "a/original")
        try folder.makeLink("third", to: "a/original")
        var tree = try DiskScanner(path: folder.path).runBlocking().tree
        #expect(try reopened(tree).summary == tree.summary)
        tree.removeExistingItem(try tree.id("third"))
        #expect(try reopened(tree).summary == tree.summary)
    }

    @Test func theTopOfADisk() throws {
        let tree = try reopened(FileTree(root: "/", [.folder("Users", [.file("a", 1)])]))
        #expect(tree.name(of: .root) == "/")
        #expect(tree.node(atPath: "/Users/a") != nil)
        #expect(try reopened(FileTree(root: "/", [])).nodes.count == 1)
    }

    // MARK: Files that aren't all right

    /// Makes the checksum right again, as someone would who changes a file on purpose.
    private func signed(_ bytes: [UInt8]) -> [UInt8] {
        let sum = CRC32.checksum(of: bytes.dropLast(4))
        return bytes.dropLast(4) + (0..<4).map { UInt8(truncatingIfNeeded: sum >> ($0 * 8)) }
    }

    private func error(for bytes: [UInt8]) -> SavedScanError? {
        do {
            _ = try SavedScan(bytes: bytes)
            return nil
        } catch {
            return error as? SavedScanError
        }
    }

    @Test func damageIsNoticed() throws {
        let bytes = try SavedScan(tree: .random(seed: 3, items: 40), details: details).bytes()
        #expect(error(for: []) == .notASavedScan)
        #expect(error(for: Array("Path,Type,Kind".utf8)) == .notASavedScan)
        for length in 0..<bytes.count {
            let expected: SavedScanError = length < SavedScan.signature.count ? .notASavedScan : .damaged
            #expect(error(for: Array(bytes[..<length])) == expected)
        }
        for index in SavedScan.signature.count + 1..<bytes.count {
            var changed = bytes
            changed[index] ^= 0x20
            #expect(error(for: changed) == .damaged)
        }
        #expect(error(for: bytes + [0]) == .damaged)
        var newer = bytes
        newer[SavedScan.signature.count] = 2
        #expect(error(for: signed(newer)) == .fromNewerVersion)
    }

    /// Whatever is in a file, the app must never crash, and never show something that can't be.
    @Test(arguments: 1...8) func nothingInAFileIsTakenForGranted(seed: UInt64) throws {
        var generator = SeededGenerator(seed: seed)
        let bytes = try SavedScan(tree: .random(seed: seed, items: 60), details: details).bytes()
        var opened = 0
        for _ in 0..<1_500 {
            var changed = bytes
            for _ in 0..<Int.random(in: 1...3, using: &generator) {
                let index = Int.random(in: SavedScan.signature.count..<changed.count - 4, using: &generator)
                switch Int.random(in: 0..<4, using: &generator) {
                case 0: changed[index] = .random(in: 0...255, using: &generator)
                case 1: changed[index] ^= 1 << Int.random(in: 0..<8, using: &generator)
                case 2: changed.remove(at: index)
                default: changed.insert(.random(in: 0...255, using: &generator), at: index)
                }
            }
            guard let scan = try? SavedScan(bytes: signed(changed)) else { continue }
            opened += 1
            scan.tree.checkInvariants(sorted: false)
            #expect(try SavedScan(bytes: scan.bytes()).tree[.root].allocated == scan.tree[.root].allocated)
            try useEverything(on: scan)
        }
        #expect(opened > 0, "Otherwise this doesn't test much")
    }

    /// Does what the app does with a scan. Nothing of that may crash.
    private func useEverything(on scan: SavedScan) throws {
        let tree = scan.tree
        for metric in [SizeMetric.allocated, .logical] {
            var options = TreemapLayout.Options()
            options.metric = metric
            (options.showsFreeSpace, options.showsOtherSpace) = (true, true)
            let layout = TreemapLayout(tree: tree, root: .root, width: 90, height: 60, options: options)
            let comparison = try #require(TreeComparison(of: tree, with: tree))
            for coloring in [TreemapColoring.age(at: 1_800_000_000), .change(comparison)] {
                _ = TreemapColors(coloring, for: layout, of: tree, metric: metric, dark: false)
            }
            let colors = TreemapColors(.kind, for: layout, of: tree, metric: metric, dark: false)
            _ = TreemapImage(layout: layout, colors: colors, dark: false)
            _ = tree.items(pickedBy: FileFilter(minimumSize: 9), metric: metric, opensPackages: false, at: 1_800_000_000)
            _ = comparison.summary(of: tree, in: .root, metric: metric, opensPackages: false, limit: 20)
            _ = tree.usage(in: .root, metric: metric, opensPackages: true)
            _ = tree.largestFiles(in: .root, limit: 20, metric: metric, opensPackages: true)
            _ = tree.search(for: "fi", in: .root, limit: 20, metric: metric)
        }
        for id in tree.allIDs {
            _ = ItemGroup([id], in: tree)
            _ = tree.url(of: id)
            #expect(!tree.canMoveToTrash(id))
        }
        for format in ScanExport.Format.allCases {
            try ScanExport.write(scan, as: format, to: URL(fileURLWithPath: "/dev/null"))
        }
    }

    @Test(arguments: ["..", ".", "a/b", "/etc", "../../Users", "", "a\0b"])
    func aNameCanNotLeadSomewhereElse(name: String) throws {
        let bytes = try SavedScan(tree: FileTree([.file(name, 1)]), details: details).bytes()
        #expect(error(for: bytes) == .damaged)
    }

    @Test(arguments: ["", "relative", "/a/../b", "/a/./b", "/a//b", "/a/", "//", "/a\0b"])
    func aFolderHasAProperPath(path: String) throws {
        let bytes = try SavedScan(tree: FileTree(root: path, [.file("x", 1)]), details: details).bytes()
        #expect(error(for: bytes) == .damaged)
    }

    @Test func sizesCanNotBeTooLarge() throws {
        var tree = FileTree([.file("a", 1), .file("b", 1)])
        for index in 1...2 { tree.nodes[index].allocated = SizeLimit.total / 2 }
        #expect(throws: Never.self) { try reopened(tree) }
        tree.nodes[1].allocated += 1
        #expect(throws: SavedScanError.damaged) { try reopened(tree) }
        for index in 1...2 { (tree.nodes[index].allocated, tree.nodes[index].logical) = (1, .max - 1) }
        #expect(throws: SavedScanError.damaged) { try reopened(tree) }
        for space in [
            Volume.Space(capacity: .max, free: 0, available: 0), .init(capacity: 9, free: -1, available: 0),
            .init(capacity: 9, free: 0, available: .max), .init(capacity: 9, free: 10, available: 10),
        ] {
            var details = details
            details.space = space
            let bytes = try SavedScan(tree: FileTree([.file("a", 1)]), details: details).bytes()
            #expect(error(for: bytes) == .damaged)
        }
    }

    @Test func somethingElseInsteadOfAFile() throws {
        let folder = try TemporaryFolder()
        try folder.makeFile("text", bytes: 20)
        try #require(mkfifo(folder.absolute("pipe"), 0o600) == 0)
        for name in ["text", "pipe", "missing", ""] {
            let url = URL(fileURLWithPath: folder.absolute(name))
            #expect(!SavedScan.isSavedScan(url), "\(name)")
            if name != "pipe" { #expect(throws: (any Error).self, "\(name)") { try SavedScan(contentsOf: url) } }
        }
        #expect(throws: SavedScanError.notASavedScan) {
            try SavedScan(contentsOf: URL(fileURLWithPath: folder.absolute("text")))
        }
        #expect(throws: CocoaError.self) { try SavedScan(contentsOf: URL(fileURLWithPath: folder.absolute("missing"))) }
    }

    /// Backups that contain themselves, and programs that went wrong, can leave thousands of folders inside each other.
    @Test func foldersInsideFolders() throws {
        @Sendable func tree(depth: Int) -> FileTree {
            var nodes = ContiguousArray(repeating: FileTree.Node(), count: depth + 2)
            for index in nodes.indices {
                nodes[index].parent = UInt32(max(index - 1, 0))
                (nodes[index].nameLength, nodes[index].fileCount) = (1, 1)
                (nodes[index].allocated, nodes[index].logical) = (1, 1)
                if index <= depth {
                    (nodes[index].flags, nodes[index].kind) = (.directory, BuiltInKind.folder.rawValue)
                    (nodes[index].firstChild, nodes[index].childCount) = (UInt32(index + 1), 1)
                }
            }
            return FileTree(nodes: nodes, names: [0x61], kinds: KindRegistry().makeKinds(), rootPath: "/a")
        }
        #expect(throws: SavedScanError.damaged) { try reopened(tree(depth: 5_000)) }

        // The threads that do this work in the app only have 512 KB for calls inside calls. Half of that should do, unless
        // the compiler doesn't optimise anything.
        let problem = Mutex<(any Error)?>(nil)
        let isDone = DispatchSemaphore(value: 0)
        let thread = Thread {
            do {
                let scan = SavedScan(tree: try reopened(tree(depth: 4_000)), details: details)
                #expect(scan.tree.nodes.count == 4_002)
                try useEverything(on: scan)
            } catch {
                problem.withLock { $0 = error }
            }
            isDone.signal()
        }
        thread.stackSize = _isDebugAssertConfiguration() ? 8 << 20 : 256 << 10
        thread.start()
        isDone.wait()
        if let error = problem.withLock({ $0 }) { throw error }
    }

    // MARK: Exporting

    private let example = FileTree([
        .folder("Films", [.file("one, two.mov", 900, logical: 800), .file("say \"hi\".mp4", 50)]),
        .folder("Tool.app", [.file("Tool", 70)]), .file("line\nbreak", 20), .folder("empty", []),
    ])

    private func export(_ tree: FileTree, as format: ScanExport.Format, marksEncoding: Bool = false) throws -> String {
        let folder = try TemporaryFolder()
        let url = URL(fileURLWithPath: folder.absolute("export"))
        try folder.makeFile("export", bytes: 5)
        try ScanExport.write(SavedScan(tree: tree, details: details), as: format, to: url, marksEncoding: marksEncoding)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["export"], "Nothing else is left")
        return String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    @Test func exportingATable() throws {
        var tree = example
        tree.setVolumeSpace(free: 5, other: 5)
        let text = try export(tree, as: .csv)
        let time = try #require(text.split(separator: "\n").dropFirst().first?.split(separator: ",").dropFirst(6).first)
        #expect(time.hasPrefix("2023-11-1") && time.hasSuffix(":20"), "It's 2023-11-14 22:13:20 in Greenwich")
        #expect(
            text == """
                Path,Type,Kind,Size on disk (bytes),Size of contents (bytes),Files,Modified,Note
                /scan,Folder,Folder,1040,940,4,\(time),
                /scan/Films,Folder,Folder,950,850,2,\(time),
                "/scan/Films/one, two.mov",File,\(tree.kinds[tree.kinds.firstIndex { $0.fileExtension == "mov" }!].name),900,800,1,\(time),
                "/scan/Films/say ""hi"".mp4",File,\(tree.kinds[tree.kinds.firstIndex { $0.fileExtension == "mp4" }!].name),50,50,1,\(time),
                /scan/Tool.app,Package,\(tree.kinds[tree.kinds.firstIndex { $0.fileExtension == "app" }!].name),70,70,1,\(time),
                /scan/Tool.app/Tool,File,Document without extension,70,70,1,\(time),
                "/scan/line
                break",File,Document without extension,20,20,1,\(time),
                /scan/empty,Folder,Folder,0,0,0,,

                """)
        #expect(try export(tree, as: .csv, marksEncoding: true) == "\u{FEFF}" + text)
    }

    @Test func exportingObjects() throws {
        struct File: Decodable {
            struct Node: Decodable, Equatable {
                var name: String
                var type: String
                var `extension`: String?
                var sizeOnDisk: Int64
                var sizeOfContents: Int64
                var files: Int?
                var modified: Date?
                var notes: [String]?
                var contents: [Node]?
            }
            var scannedFolder: String
            var date: Date
            var contents: Node
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(File.self, from: Data(export(example, as: .json).utf8))
        #expect(file.scannedFolder == "/scan")
        #expect(file.date == details.date)
        let root = file.contents
        #expect((root.name, root.type, root.sizeOnDisk, root.sizeOfContents, root.files) == ("scan", "folder", 1040, 940, 4))
        #expect(root.contents?.map(\.name) == ["Films", "Tool.app", "line\nbreak", "empty"])
        #expect(root.contents?.map(\.type) == ["folder", "package", "file", "folder"])
        #expect(root.contents?[0].contents?.map(\.name) == ["one, two.mov", "say \"hi\".mp4"])
        #expect(root.contents?[0].contents?[0].extension == "mov")
        #expect(root.contents?[2].modified == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(root.contents?[3].contents == nil)
        #expect(throws: Never.self) { try decoder.decode(File.self, from: Data(export(FileTree([]), as: .json).utf8)) }

        func count(_ node: File.Node) -> Int { 1 + (node.contents ?? []).reduce(0) { $0 + count($1) } }
        let large = FileTree.random(seed: 4, items: 6_000)
        let again = try decoder.decode(File.self, from: Data(export(large, as: .json).utf8))
        #expect(count(again.contents) == large.nodes.count)
        #expect(try export(large, as: .csv).split(separator: "\n").count == large.nodes.count + 1)
    }

    @Test func whatToKnowAboutAnItem() throws {
        var tree = FileTree([.file("a", 9), .file("b", 8), .file("c", 7), .file("d\u{1}", 6)])
        tree.nodes[1].flags = [.severalNames]
        tree.nodes[2].flags = [.severalNames, .hardLink]
        tree.nodes[3].flags = [.symbolicLink, .cloudOnly]
        let table = try export(tree, as: .csv).split(separator: "\n").map { $0.split(separator: ",").map(String.init) }
        #expect(table.map { $0.last } == [
            "Note", table[1].last, "Has more than one name.", "Another name of a file that’s counted elsewhere.",
            "In the cloud.", table[5].last,
        ])
        #expect(table[4][1] == "Alias")
        let objects = try export(tree, as: .json)
        for text in ["\"d\\u0001\"", "[\"countedElsewhere\"]", "[\"severalNames\"]", "[\"inTheCloud\"]", "\"alias\""] {
            #expect(objects.contains(text), "\(text)")
        }
    }

    @Test func exportingToAPlaceThatDoesNotWork() async throws {
        let folder = try TemporaryFolder()
        let scan = SavedScan(tree: .random(seed: 2, items: 9_000), details: details)
        for place in ["missing/a.csv", ""] {
            let url = URL(fileURLWithPath: folder.absolute(place))
            #expect(throws: (any Error).self, "\(place)") { try ScanExport.write(scan, as: .csv, to: url) }
            #expect(throws: (any Error).self, "\(place)") { try scan.write(to: url) }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [])
        // Someone stops it. The file that was there before is still the same.
        try folder.makeFile("old.csv", bytes: 3)
        let path = folder.absolute("old.csv")
        for isExport in [true, false] {
            let task = Task.detached {
                while !Task.isCancelled { await Task.yield() }
                let url = URL(fileURLWithPath: path)
                if isExport { try ScanExport.write(scan, as: .csv, to: url) } else { try scan.write(to: url) }
            }
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["old.csv"])
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)).count == 3)
        // A link still leads to the same place.
        try #require(symlink(path, folder.absolute("link.csv")) == 0)
        try ScanExport.write(scan, as: .csv, to: URL(fileURLWithPath: folder.absolute("link.csv")))
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)).count > 100_000)
        var link = stat()
        #expect(lstat(folder.absolute("link.csv"), &link) == 0 && link.st_mode & S_IFMT == S_IFLNK)
        // That's not a file that could be replaced.
        try ScanExport.write(scan, as: .csv, to: URL(fileURLWithPath: "/dev/null"))
        var info = stat()
        #expect(stat("/dev/null", &info) == 0 && info.st_mode & S_IFMT == S_IFCHR)
    }
}

@Suite struct LZ4Tests {
    /// Bytes that repeat in many ways.
    private func sample(_ generator: inout SeededGenerator) -> [UInt8] {
        var bytes: [UInt8] = []
        for _ in 0..<Int.random(in: 0..<40, using: &generator) {
            let count = Int(pow(2, Double.random(in: 0..<14, using: &generator)))
            switch Int.random(in: 0..<4, using: &generator) {
            case 0: bytes += repeatElement(.random(in: 0...255, using: &generator), count: count)
            case 1: bytes += (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
            case 2: bytes += (0..<count).map { UInt8(truncatingIfNeeded: $0 / 3 % 7) }
            default: bytes += bytes.suffix(Int.random(in: 0...70_000, using: &generator)).prefix(count)
            }
        }
        return bytes
    }

    @Test(arguments: 1...6) func packingAndUnpacking(seed: UInt64) {
        var generator = SeededGenerator(seed: seed)
        for _ in 0..<12 {
            let bytes = sample(&generator)
            let packed = LZ4.compressed(bytes)
            #expect(LZ4.decompressed(packed[...], count: bytes.count) == bytes)
            #expect(packed.count <= bytes.count + bytes.count / 255 + 16)
            for count in [bytes.count - 1, bytes.count + 1, -1, .max] {
                #expect(LZ4.decompressed(packed[...], count: count) == nil)
            }
            #if canImport(Compression)
            // Apple's library understands it, and the other way round.
            guard !bytes.isEmpty else { continue }
            var unpacked = [UInt8](repeating: 0, count: bytes.count + 1)
            let size = compression_decode_buffer(
                &unpacked, unpacked.count, packed, packed.count, nil, COMPRESSION_LZ4_RAW)
            #expect(Array(unpacked[..<size]) == bytes)
            // It wants more room than it needs.
            var theirs = [UInt8](repeating: 0, count: bytes.count * 2 + 1024)
            let length = compression_encode_buffer(&theirs, theirs.count, bytes, bytes.count, nil, COMPRESSION_LZ4_RAW)
            #expect(LZ4.decompressed(theirs[..<length], count: bytes.count) == bytes)
            #endif
        }
    }

    @Test func aFewBytes() {
        for count in 0..<40 {
            let bytes = (0..<count).map { UInt8($0 % 3) }
            #expect(LZ4.decompressed(LZ4.compressed(bytes)[...], count: count) == bytes)
        }
        #expect(LZ4.decompressed([], count: 0) == nil, "Even nothing takes a byte")
        #expect(LZ4.compressed([UInt8](repeating: 9, count: 1_000_000)).count < 4_000)
        // "abcabcabcabcabcabc" and five more letters, put together by hand.
        #expect(LZ4.decompressed([0x3B, 97, 98, 99, 3, 0, 0x50, 1, 2, 3, 4, 5], count: 23)
            == Array("abcabcabcabcabcabc".utf8) + [1, 2, 3, 4, 5])
    }

    @Test(arguments: 1...4) func damagedData(seed: UInt64) {
        var generator = SeededGenerator(seed: seed)
        for _ in 0..<300 {
            var bytes = LZ4.compressed((0..<600).map { _ in UInt8.random(in: 0...3, using: &generator) })
            for _ in 0..<3 { bytes[Int.random(in: 0..<bytes.count, using: &generator)] = .random(in: 0...255, using: &generator) }
            let count = Int.random(in: 0..<2_000, using: &generator)
            if let result = LZ4.decompressed(bytes[...], count: count) { #expect(result.count == count) }
            let noise = (0..<50).map { _ in UInt8.random(in: 0...255, using: &generator) }
            if let result = LZ4.decompressed(noise[...], count: count) { #expect(result.count == count) }
        }
    }

    @Test func checksums() {
        #expect(CRC32.checksum(of: []) == 0)
        #expect(CRC32.checksum(of: Array("123456789".utf8)[...]) == 0xCBF4_3926)
    }
}
