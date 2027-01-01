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

    private func colors(_ coloring: TreemapColoring, for layout: TreemapLayout, dark: Bool) -> TreemapColors {
        TreemapColors(coloring, for: layout, of: tree, metric: .allocated, dark: dark)
    }

    /// Lets the GPU draw one frame of a transition. Returns blue, green, red and alpha of each pixel.
    private func draw(
        from old: TreemapLayout, _ oldColoring: TreemapColoring = .kind, to new: TreemapLayout,
        _ newColoring: TreemapColoring = .kind, progress: Float, dark: Bool = false
    ) throws -> [UInt8] {
        let scene = renderer.makeScene(
            TreemapTransition(from: old, to: new),
            from: .init(layout: old, colors: colors(oldColoring, for: old, dark: dark)),
            to: .init(layout: new, colors: colors(newColoring, for: new, dark: dark)), dark: dark)
        let texture = try #require(buffers.next(width: size.width, height: size.height))
        renderer.draw(scene, progress: progress, scale: 2, into: texture)
        var pixels = [UInt8](repeating: 0, count: size.width * size.height * 4)
        texture.getBytes(
            &pixels, bytesPerRow: size.width * 4, from: MTLRegionMake2D(0, 0, size.width, size.height), mipmapLevel: 0)
        return pixels
    }

    /// Checks a picture against one that the CPU has drawn.
    private func expect(
        _ gpu: [UInt8], toShow layout: TreemapLayout, _ coloring: TreemapColoring = .kind, dark: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let cpu = TreemapImage(layout: layout, colors: colors(coloring, for: layout, dark: dark), dark: dark).pixels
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

    /// Colours can get another meaning while every tile stays where it is.
    @Test(arguments: [false, true])
    func colorsChange(dark: Bool) throws {
        let layout = layout(of: .root)
        let comparison = try #require(TreeComparison(of: tree, with: FileTree.random(seed: 32)))
        let colorings = [TreemapColoring.kind, .age(at: FileTree.randomNow), .change(comparison), .kind]
        for (old, new) in zip(colorings, colorings.dropFirst()) {
            let start = try draw(from: layout, old, to: layout, new, progress: 0, dark: dark)
            expect(start, toShow: layout, old, dark: dark)
            let end = try draw(from: layout, old, to: layout, new, progress: 1, dark: dark)
            expect(end, toShow: layout, new, dark: dark)
            let changed = zip(start, end).count { abs(Int($0.0) - Int($0.1)) > 3 }
            #expect(changed > 100_000)
        }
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
