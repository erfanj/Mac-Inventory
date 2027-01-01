import Foundation
import Testing

@testable import InventoryCore

@Suite struct QueryTests {
    let tree = FileTree([
        .folder("Pictures", [.file("beach.jpg", 500), .file("Été.jpg", 300), .file("clip.mov", 5_000)]),
        .folder("Tool.app", [.file("Tool", 700), .file("sound.aiff", 200)]),
        .folder("Café beach", [.file("menu.pdf", 90), .file("beach plan.pdf", 80)]),
        .file("nothing.txt", 0),
    ])

    private func names(_ ids: [NodeID]) -> [String] { ids.map(tree.name) }

    @Test func usageByCategory() throws {
        let open = tree.usage(in: .root, metric: .allocated, opensPackages: true)
        #expect(open.map(\.category) == [.video, .images, .other, .audio, .documents])
        #expect(open.map(\.bytes) == [5_000, 800, 700, 200, 170])
        #expect(open.reduce(0) { $0 + $1.bytes } == tree[.root].allocated)
        #expect(open.reduce(0) { $0 + $1.files } == Int(tree[.root].fileCount))
        let images = try #require(open.first { $0.category == .images })
        #expect(images.kinds.count == 1)
        #expect(images.kinds[0].kind.fileExtension == "jpg")

        // A closed package is a single file of its own kind.
        let closed = tree.usage(in: .root, metric: .allocated, opensPackages: false)
        #expect(closed.first { $0.category == .apps }?.bytes == 900)
        #expect(closed.first { $0.category == .apps }?.files == 1)
        #expect(closed.reduce(0) { $0 + $1.bytes } == tree[.root].allocated)

        #expect(tree.usage(in: try tree.id("Pictures"), metric: .allocated, opensPackages: true).count == 2)
        #expect(tree.usage(in: try tree.id("Pictures/clip.mov"), metric: .allocated, opensPackages: true).count == 1)
    }

    @Test func usageLeavesOutWhatIsGone() throws {
        var changed = tree
        _ = changed.remove(try tree.id("Pictures"))
        changed.setVolumeSpace(free: 1_000_000, other: 1_000_000)
        let usage = changed.usage(in: .root, metric: .allocated, opensPackages: true)
        #expect(usage.reduce(0) { $0 + $1.bytes } == changed[.root].allocated)
        #expect(!usage.contains { $0.category == .video })
    }

    @Test func largestFiles() {
        let largest = tree.largestFiles(in: .root, limit: 3, metric: .allocated, opensPackages: true)
        #expect(names(largest) == ["clip.mov", "Tool", "beach.jpg"])
        let closed = tree.largestFiles(in: .root, limit: 3, metric: .allocated, opensPackages: false)
        #expect(names(closed) == ["clip.mov", "Tool.app", "beach.jpg"])
        let images = tree.largestFiles(in: .root, limit: 9, metric: .allocated, opensPackages: true) {
            tree.kind(of: $0).category == .images
        }
        #expect(names(images) == ["beach.jpg", "Été.jpg"])
    }

    @Test(arguments: [SizeMetric.allocated, .logical])
    func largestFilesMatchesSorting(metric: SizeMetric) {
        let tree = FileTree.random(seed: 21)
        let files = tree.allIDs.filter { !tree[$0].isDirectory && tree[$0].size(metric) > 0 }
        let expected = files.map { tree[$0].size(metric) }.sorted(by: >).prefix(100)
        let found = tree.largestFiles(in: .root, limit: 100, metric: metric, opensPackages: true)
        #expect(found.map { tree[$0].size(metric) } == Array(expected))
        #expect(Set(found).count == found.count)
    }

    @Test func searching() throws {
        let matches = tree.search(for: "BEACH", in: .root, limit: 10, metric: .allocated)
        // The plan is inside a folder that matches, so it isn't listed separately.
        #expect(names(matches.items) == ["beach.jpg", "Café beach"])
        #expect(matches.count == 2)
        #expect(matches.bytes == 670)
        for (path, expected) in [
            ("Pictures", true), ("Pictures/beach.jpg", true), ("Pictures/clip.mov", false), ("Tool.app", false),
            ("Café beach/menu.pdf", true), ("Café beach/beach plan.pdf", true),
        ] { #expect(matches.touched.contains(try tree.id(path)) == expected, "\(path)") }
        #expect(matches.touched.contains(.root))
    }

    @Test(arguments: ["é", "É", "café", "CAFÉ", "Cafe\u{301}", "été"])
    func searchingForAccentedLetters(text: String) {
        #expect(tree.search(for: text, in: .root, limit: 10, metric: .allocated).count > 0)
    }

    @Test func searchingFindsBothWaysOfStoringAccents() {
        let tree = FileTree([.file("Caf\u{E9}.txt", 1), .file("Cafe\u{301} 2.txt", 2)])
        #expect(tree.search(for: "café", in: .root, limit: 10, metric: .allocated).count == 2)
    }

    @Test func searchLimits() throws {
        let matches = tree.search(for: ".", in: .root, limit: 2, metric: .allocated)
        #expect(names(matches.items) == ["clip.mov", "Tool.app"])
        #expect(matches.count == 7)
        #expect(tree.search(for: "", in: .root, limit: 2, metric: .allocated).count == 0)
        #expect(tree.search(for: "zebra", in: .root, limit: 2, metric: .allocated).items.isEmpty)
        #expect(tree.search(for: "beach", in: try tree.id("Pictures"), limit: 9, metric: .allocated).count == 1)
    }

    @Test func searchMatchesAPlainLoop() {
        let tree = FileTree.random(seed: 33, items: 5_000)
        let expected = tree.allIDs.dropFirst().filter { id in
            tree.name(of: id).contains("7")
                && !tree.ancestors(of: id).dropFirst().contains { tree.name(of: $0).contains("7") }
        }
        let matches = tree.search(for: "7", in: .root, limit: 100_000, metric: .allocated)
        #expect(Set(matches.items) == Set(expected))
        #expect(matches.count == expected.count)
        #expect(matches.bytes == expected.reduce(0) { $0 + tree[$1].allocated })
    }
}

@Suite struct KindTests {
    private func fileExtension(of name: String) -> String? {
        Array(name.utf8).withUnsafeBufferPointer { ExtensionKey(filename: $0)?.string }
    }

    @Test(arguments: [
        ("photo.jpg", "jpg"), ("PHOTO.JPG", "jpg"), ("archive.tar.gz", "gz"), ("a.b", "b"), ("x.db-wal", "db-wal"),
        ("song.mp3", "mp3"), ("long.abcdefghijklmno", "abcdefghijklmno"), ("two words.txt", "txt"), ("日本.pdf", "pdf"),
    ])
    func recognizesExtensions(name: String, expected: String) { #expect(fileExtension(of: name) == expected) }

    @Test(arguments: [
        "README", ".zshrc", "log.1", "name.", "", ".", "..", "too.abcdefghijklmnop", "v1.2 final", "file.日本",
        "report.2024",
    ])
    func ignoresOtherSuffixes(name: String) { #expect(fileExtension(of: name) == nil) }

    @Test func categories() {
        func category(_ name: String) -> FileCategory { KindCatalog.kind(id: 16, fileExtension: name).category }
        #expect(category("mov") == .video)
        #expect(category("heic") == .images)
        #expect(category("flac") == .audio)
        #expect(category("pages") == .documents)
        #expect(category("dylib") == .apps)
        #expect(category("dmg") == .archives)
        #expect(category("swift") == .code)
        #expect(category("sqlite") == .data)
        #expect(category("xyzzy") == .other)
        #expect(KindCatalog.kind(id: 16, fileExtension: "app").isPackage)
        #expect(!KindCatalog.kind(id: 16, fileExtension: "mov").isPackage)
    }

    @Test func eachExtensionGetsOneNumber() {
        let registry = KindRegistry()
        var first = KindLookup(registry: registry)
        var second = KindLookup(registry: registry)
        // More than the cache holds, so that entries get replaced.
        let keys = (0..<2_000).map { number in
            Array("file.x\(number)".utf8).withUnsafeBufferPointer { ExtensionKey(filename: $0)! }
        }
        let numbers = keys.map { first.number(for: $0) }
        #expect(Set(numbers).count == 2_000)
        #expect(keys.reversed().map { second.number(for: $0) } == numbers.reversed())
        let kinds = registry.makeKinds()
        #expect(kinds.count == 2_016)
        #expect(zip(keys, numbers).allSatisfy { kinds[Int($1)].fileExtension == $0.string && kinds[Int($1)].id == $1 })
    }
}
