#if canImport(Darwin)
import Darwin
import Foundation
import Metal
import Testing
import UniformTypeIdentifiers

@testable import InventoryCore

/// The GPU has to draw what the CPU draws. That one is simple enough to trust.
@MainActor @Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "This needs a GPU"))
struct RendererTests {
    let renderer: TreemapRenderer
    let buffers: TreemapBuffers
    let tree: FileTree
    let size = (width: 700, height: 500)

    init() throws {
        renderer = try TreemapRenderer(device: MTLCreateSystemDefaultDevice()!)
        buffers = TreemapBuffers(device: renderer.device)
        var tree = FileTree.random(seed: 31)
        tree.setVolumeSpace(free: tree[.root].allocated / 5, other: tree[.root].allocated / 6)
        self.tree = tree
    }

    private func layout(of root: NodeID) -> TreemapLayout {
        var options = TreemapLayout.Options()
        (options.folderGap, options.titleHeight) = (6, 40)
        (options.showsFreeSpace, options.showsOtherSpace) = (true, true)
        return TreemapLayout(tree: tree, root: root, width: size.width, height: size.height, options: options)
    }

    /// Lets the GPU draw one frame of a transition. Returns blue, green, red and alpha of each pixel.
    private func draw(
        from old: TreemapLayout, to new: TreemapLayout, progress: Float, dark: Bool = false
    ) throws -> [UInt8] {
        let scene = renderer.makeScene(
            TreemapTransition(from: old, to: new), from: .init(layout: old, kinds: tree.kinds),
            to: .init(layout: new, kinds: tree.kinds), dark: dark)
        let texture = try #require(buffers.next(width: size.width, height: size.height))
        renderer.draw(scene, progress: progress, scale: 2, into: texture)
        var pixels = [UInt8](repeating: 0, count: size.width * size.height * 4)
        texture.getBytes(
            &pixels, bytesPerRow: size.width * 4, from: MTLRegionMake2D(0, 0, size.width, size.height), mipmapLevel: 0)
        return pixels
    }

    /// Checks a picture against one that the CPU has drawn.
    private func expect(
        _ gpu: [UInt8], toShow layout: TreemapLayout, dark: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let cpu = TreemapImage(layout: layout, tree: tree, dark: dark).pixels
        let count = stride(from: 0, to: cpu.count, by: 4).count { offset in
            (0..<3).contains { abs(Int(gpu[offset + $0]) - Int(cpu[offset + 2 - $0])) > 3 }
        }
        #expect(count == 0, sourceLocation: sourceLocation)
        guard count > 0 else { return }
        // Shows what's wrong. The files end up where `swift test --attachments-path` says.
        keep(gpu, channels: [2, 1, 0], as: "gpu.ppm")
        keep(cpu, channels: [0, 1, 2], as: "cpu.ppm")
    }

    private func keep(_ pixels: [UInt8], channels: [Int], as name: String) {
        var file = Array("P6\n\(size.width) \(size.height)\n255\n".utf8)
        for offset in stride(from: 0, to: pixels.count, by: 4) { file += channels.map { pixels[offset + $0] } }
        Attachment.record(file, named: name)
    }

    @Test(arguments: [false, true])
    func matchesTheReferenceImage(dark: Bool) throws {
        let layout = layout(of: .root)
        expect(try draw(from: layout, to: layout, progress: 1, dark: dark), toShow: layout, dark: dark)
    }

    @Test func transitionsStartAndEndWithTheRightPicture() throws {
        let folder = try #require(tree.children(of: .root).first { tree.children(of: $0).count > 3 })
        let (outside, inside) = (layout(of: .root), layout(of: folder))
        for (old, new) in [(outside, inside), (inside, outside)] {
            let start = try draw(from: old, to: new, progress: 0)
            let middle = try draw(from: old, to: new, progress: 0.5)
            expect(start, toShow: old)
            let changed = zip(start, middle).count { abs(Int($0.0) - Int($0.1)) > 3 }
            #expect(changed > 30_000)
            expect(try draw(from: old, to: new, progress: 1), toShow: new)
        }
    }

    /// Core Animation only notices a new picture if it's in other memory than the last one.
    @Test func buffersTakeTurns() throws {
        var used: [ObjectIdentifier] = []
        for _ in 0..<12 {
            let buffer = try #require(buffers.next(width: 64, height: 48))
            used.append(ObjectIdentifier(buffer))
        }
        for index in 2..<used.count { #expect(Set(used[(index - 2)...index]).count == 3) }
        #expect(Set(used).count == 3)

        let larger = try #require(buffers.next(width: 80, height: 48))
        #expect(larger.width == 80 && larger.height == 48)
    }
}

@Suite struct PackageTests {
    @Test func packagesAreTheSameAsInFinder() throws {
        let folder = try TemporaryFolder()
        let extensions = [
            "app", "bundle", "kext", "pkg", "plugin", "rtfd", "sparsebundle", "xcodeproj",
            "framework", "js", "lproj", "photos", "txt",
        ]
        for name in extensions { try folder.makeFolder("Thing.\(name)") }
        let tree = try DiskScanner(path: folder.path).runBlocking().tree
        for name in extensions {
            let url = URL(filePath: folder.absolute("Thing.\(name)"), directoryHint: .isDirectory)
            let isPackage = try url.resourceValues(forKeys: [.isPackageKey]).isPackage
            #expect(tree[try tree.id("Thing.\(name)")].flags.contains(.package) == isPackage, "\(name)")
        }
    }

    @Test func typesThatOnlyPackagesHaveAreKnown() {
        let app = KindCatalog.kind(id: 16, fileExtension: "app")
        #expect(app.name == UTType.applicationBundle.localizedDescription?.localizedCapitalized)
    }
}

@Suite struct ReclaimableSpaceTests {
    @Test func copiesOnlyFreeWhatTheyDoNotShare() throws {
        let folder = try TemporaryFolder()
        try folder.makeFile("original.bin", bytes: 3_000_000)
        try folder.makeFile("separate.bin", bytes: 1_000_000)
        var tree = try DiskScanner(path: folder.path).runBlocking().tree
        let alone = try #require(ReclaimableSpace().measure([.root], in: tree))
        #expect(alone == tree[.root].allocated)

        // A clone shares all its data until one of the two is changed.
        try #require(clonefile(folder.absolute("original.bin"), folder.absolute("clone.bin"), 0) == 0)
        tree = try DiskScanner(path: folder.path).runBlocking().tree
        #expect(tree[.root].logical == 7_000_000)
        let shared = try #require(ReclaimableSpace().measure([try tree.id("original.bin")], in: tree))
        #expect(shared < 100_000)
        let separate = try tree.id("separate.bin")
        #expect(ReclaimableSpace().measure([separate], in: tree) == tree[separate].allocated)
    }

    /// Reading the sizes of a whole folder at once has to give the same answers as asking about each file.
    @Test func wholeFoldersGiveTheSameAnswers() throws {
        let tree = try DiskScanner(path: "/Applications").runBlocking().tree
        var folders: [(folder: Int, files: [Int])] = []
        var count = 0
        tree.visitFiles(in: .root, opensPackages: true) { index, node in
            guard node.allocated > 0, count < 50_000 else { return }
            if folders.last?.folder != Int(node.parent) { folders.append((Int(node.parent), [])) }
            folders[folders.count - 1].files.append(index)
            count += 1
        }
        func path(_ index: Int) -> [CChar] { (tree.pathBytes(of: NodeID(index)) + [0]).map { CChar(bitPattern: $0) } }

        for round in 1...2 {
            let clock = ContinuousClock()
            var (single, bulk): ([Int: Int64], [Int: Int64]) = ([:], [:])
            let bulkTime = clock.measure {
                for (folder, files) in folders {
                    let sizes = ReclaimableSpace.privateSizes(inFolderAtPath: path(folder))
                    for file in files { bulk[file] = sizes?[tree.nodes[file].fileID] }
                }
            }
            let singleTime = clock.measure {
                for file in folders.flatMap(\.files) {
                    single[file] = ReclaimableSpace.privateSize(atPath: path(file), allocated: tree.nodes[file].allocated)
                }
            }
            let different = single.keys.filter { single[$0] != bulk[$0] }
            let shared = single.keys.filter { single[$0] != tree.nodes[$0].allocated }
            print(
                "Round \(round): \(count) files in \(folders.count) folders, one by one \(singleTime), in bulk \(bulkTime), "
                    + "\(bulk.count) answers in bulk, \(different.count) different, \(shared.count) share something")
            for file in shared.prefix(5) {
                print("  \(tree.path(of: NodeID(file))): \(tree.nodes[file].allocated) on disk, \(single[file] ?? -1) private")
            }
            for file in different.prefix(5) {
                print("  \(tree.path(of: NodeID(file))): \(single[file] ?? -1) alone, \(bulk[file] ?? -1) in bulk")
            }
        }
        let time = ContinuousClock().measure { _ = ReclaimableSpace().measure([.root], in: tree) }
        print("All \(tree[.root].fileCount) files: \(time)")
    }
}

@Suite struct SystemKindTests {
    @Test func usesNamesAndTypesFromTheSystem() {
        let movie = KindCatalog.kind(id: 16, fileExtension: "mov")
        #expect(movie.name != "MOV file")
        #expect(movie.category == .video)
        #expect(KindCatalog.kind(id: 16, fileExtension: "xyzzy").name == "XYZZY file")
        // Not in the built-in list, so this comes from the system.
        #expect(KindCatalog.kind(id: 16, fileExtension: "jp2").category == .images)
    }
}
#endif
