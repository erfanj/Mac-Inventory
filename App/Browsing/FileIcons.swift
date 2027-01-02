import AppKit
import InventoryCore
import SwiftUI
import UniformTypeIdentifiers

/// The icon of an item.
struct FileIcon: View {
    private let sources: [FileIcons.Source]
    private let size: CGFloat
    /// The last icon that was loaded, and what it was loaded for.
    @State private var loaded: (request: Request, icon: NSImage)?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private struct Request: Equatable {
        let sources: [FileIcons.Source]
        let look: FileIcons.Look
    }

    init(id: NodeID, tree: FileTree, size: CGFloat) {
        sources = FileIcons.sources(for: id, in: tree)
        self.size = size
    }

    init(url: URL, size: CGFloat) {
        sources = [.item(path: url.filePath)]
        self.size = size
    }

    /// The icon of a whole scan.
    init(target: Browser.Target, isSaved: Bool, size: CGFloat) {
        sources = isSaved ? [.type(target.space == nil ? .folder : .volume)] : [.item(path: target.url.filePath)]
        self.size = size
    }

    var body: some View {
        let look = FileIcons.Look(size: size, scale: displayScale, isDark: colorScheme == .dark)
        let request = Request(sources: sources, look: look)
        Color.clear
            .frame(width: size, height: size)
            .overlay { if let icon = icon(for: request) { Image(nsImage: icon) } }
            .accessibilityHidden(true)
            .task(id: request) { await load(request) }
    }

    private func icon(for request: Request) -> NSImage? {
        if let loaded, loaded.request == request { return loaded.icon }
        if let icon = FileIcons.best(of: request.sources, look: request.look).icon { return icon }
        // Until there's one for another display or for dark mode, the old one is better than none. But this view may have
        // shown another item before.
        return loaded.flatMap { $0.request.sources == request.sources ? $0.icon : nil }
    }

    private func load(_ request: Request) async {
        let (icon, missing) = FileIcons.best(of: request.sources, look: request.look)
        if let icon { loaded = (request, icon) }
        for source in missing {
            guard let icon = await FileIcons.load(source, look: request.look), !Task.isCancelled else { return }
            loaded = (request, icon)
        }
    }
}

/// The icons that Finder shows.
///
/// macOS only draws an icon when it's about to be shown. The first time, that can take a tenth of a second, and much
/// longer if the disk is asleep or on the network. So it happens in the background, and the app never waits for it.
@MainActor
enum FileIcons {
    enum Source: Hashable {
        case symbol(String)
        case type(UTType)
        /// Folders, apps and disks can have their own icon.
        case item(path: String)

        var isItem: Bool { if case .item = self { true } else { false } }
    }

    struct Look: Hashable {
        /// In points.
        let size: CGFloat
        /// How many pixels a point has.
        let scale: CGFloat
        let isDark: Bool
    }

    private struct Key: Hashable {
        let source: Source
        let look: Look
    }

    private static var types: [String: UTType] = [:]
    private static var ready: [Key: NSImage] = [:]
    private static var typeIcons: [Key: Task<NSImage?, Never>] = [:]
    // Icons of types shouldn't have to wait for those of items on a slow disk.
    private static let typeArtist = Artist()
    private static let itemArtist = Artist()

    /// Where the icon of an item can come from. The last one is the best.
    static func sources(for id: NodeID, in tree: FileTree) -> [Source] {
        let node = tree[id]
        let kind = tree.kind(of: id)
        if node.flags.contains(.synthetic) { return [.symbol(kind.isFreeSpace ? "square.dashed" : "gearshape")] }
        let type = Source.type(contentType(of: node, kind))
        // By now, something else can be in the place of a folder from an old scan, or nothing at all.
        return node.isDirectory && !tree.isSaved ? [type, .item(path: tree.path(of: id))] : [type]
    }

    private static func contentType(of node: FileTree.Node, _ kind: FileKind) -> UTType {
        let fileExtension = kind.fileExtension
        // An extension can stand for files as well as for packages.
        let key = (node.isDirectory ? "folder/" : "file/") + (fileExtension.isEmpty ? kind.name : fileExtension)
        if let type = types[key] { return type }
        let known = UTType(filenameExtension: fileExtension, conformingTo: node.isDirectory ? .package : .data)
        let type: UTType =
            if !fileExtension.isEmpty, let known, !known.isDynamic {
                known
            } else if node.isDirectory {
                .folder
            } else if node.flags.contains(.symbolicLink) {
                .symbolicLink
            } else {
                kind.category == .apps ? .unixExecutable : .data
            }
        types[key] = type
        return type
    }

    /// The best icon that can be shown right now, and where to load better ones from.
    static func best(of sources: [Source], look: Look) -> (icon: NSImage?, missing: ArraySlice<Source>) {
        for index in sources.indices.reversed() {
            if let icon = ready[Key(source: sources[index], look: look)] { return (icon, sources[(index + 1)...]) }
        }
        return (nil, sources[...])
    }

    /// Loads one icon. Returns nil if the task was cancelled.
    static func load(_ source: Source, look: Look) async -> NSImage? {
        let key = Key(source: source, look: look)
        if let icon = ready[key] { return icon }
        let icon: NSImage?
        if source.isItem {
            icon = await itemArtist.draw(source, look)
        } else {
            // Many files can be waiting for the same icon.
            let drawing = typeIcons[key] ?? Task { await typeArtist.draw(source, look) }
            typeIcons[key] = drawing
            icon = await drawing.value
        }
        guard let icon else { return nil }
        // There can be a lot of folders.
        if ready.count >= 1000 { ready = ready.filter { !$0.key.source.isItem } }
        ready[key] = icon
        return icon
    }

    /// Draws one icon after another, away from the main thread.
    private actor Artist {
        // A disk can take a long time to answer. Swift's own threads are too few to wait for that.
        private let queue = DispatchSerialQueue(label: "Icons", qos: .userInitiated)
        nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

        func draw(_ source: Source, _ look: Look) -> NSImage? {
            // By now, the item may have been scrolled away.
            if Task.isCancelled { return nil }
            let icon: NSImage? =
                switch source {
                case .type(let type): NSWorkspace.shared.icon(for: type)
                case .item(let path): NSWorkspace.shared.icon(forFile: path)
                case .symbol(let name):
                    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                        .withSymbolConfiguration(.init(hierarchicalColor: .secondaryLabelColor))
                }

            let pixels = Int(look.size * look.scale)
            guard
                let icon,
                let context = CGContext(
                    data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.scaleBy(x: look.scale, y: look.scale)
            let scale = look.size / max(icon.size.width, icon.size.height)
            let (width, height) = (icon.size.width * scale, icon.size.height * scale)
            let frame = CGRect(x: (look.size - width) / 2, y: (look.size - height) / 2, width: width, height: height)

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            NSAppearance(named: look.isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                icon.draw(in: frame)
            }
            NSGraphicsContext.restoreGraphicsState()
            return context.makeImage().map { NSImage(cgImage: $0, size: CGSize(width: look.size, height: look.size)) }
        }
    }
}
