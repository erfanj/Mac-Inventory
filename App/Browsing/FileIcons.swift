import AppKit
import InventoryCore
import SwiftUI
import UniformTypeIdentifiers

/// The icon of an item.
struct FileIcon: View {
    private let icon: NSImage
    private let path: String?
    private let size: CGFloat
    /// The item's own icon, once it's loaded.
    @State private var own: (path: String, icon: NSImage)?

    init(id: NodeID, tree: FileTree, size: CGFloat) {
        (icon, path) = FileIcons.icon(for: id, in: tree)
        self.size = size
    }

    init(folder: URL, size: CGFloat) {
        icon = FileIcons.loadedIcon(forFile: folder.filePath) ?? NSWorkspace.shared.icon(for: .folder)
        path = folder.filePath
        self.size = size
    }

    var body: some View {
        Image(nsImage: current)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .task(id: path) {
                if let path, let icon = await FileIcons.loadIcon(forFile: path) { own = (path, icon) }
            }
    }

    private var current: NSImage {
        // This view may have shown another item before.
        if let own, own.path == path { own.icon } else { icon }
    }
}

/// The icons that Finder shows.
///
/// Files have the icon of their type, which is always there. Folders, apps and disks can have their own. Reading that
/// takes a moment, or much longer if the disk is asleep or on the network, so the app never waits for it.
@MainActor
enum FileIcons {
    private static var byType: [String: NSImage] = [:]
    private static let freeSpace = symbol("square.dashed")
    private static let otherSpace = symbol("gearshape")
    private static let loaded = NSCache<NSString, NSImage>()
    private static let loader = Loader()

    /// The best icon that's available right now, and the path of the item if it can have its own.
    static func icon(for id: NodeID, in tree: FileTree) -> (icon: NSImage, path: String?) {
        let node = tree[id]
        let kind = tree.kind(of: id)
        if node.flags.contains(.synthetic) { return (kind.isFreeSpace ? freeSpace : otherSpace, nil) }
        let path = node.isDirectory ? tree.path(of: id) : nil
        if let path, let icon = loadedIcon(forFile: path) { return (icon, path) }

        // An extension can stand for files as well as for packages.
        let key = (node.isDirectory ? "folder/" : "file/") + (kind.fileExtension.isEmpty ? kind.name : kind.fileExtension)
        if let icon = byType[key] { return (icon, path) }
        let type: UTType? =
            if !kind.fileExtension.isEmpty {
                UTType(filenameExtension: kind.fileExtension, conformingTo: node.isDirectory ? .package : .data)
            } else if node.isDirectory {
                .folder
            } else if node.flags.contains(.symbolicLink) {
                .symbolicLink
            } else {
                kind.category == .apps ? .unixExecutable : .data
            }
        let icon = NSWorkspace.shared.icon(for: type ?? .data)
        byType[key] = icon
        return (icon, path)
    }

    static func loadedIcon(forFile path: String) -> NSImage? { loaded.object(forKey: path as NSString) }

    /// Loads the icon of a folder, an app or a disk. Returns nil if the task was cancelled.
    static func loadIcon(forFile path: String) async -> NSImage? {
        if let icon = loadedIcon(forFile: path) { return icon }
        guard let icon = await loader.icon(forFile: path) else { return nil }
        loaded.setObject(icon, forKey: path as NSString)
        return icon
    }

    private static func symbol(_ name: String) -> NSImage {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        return image?.withSymbolConfiguration(.init(hierarchicalColor: .secondaryLabelColor)) ?? NSImage()
    }

    /// Loads one icon after another, away from the main thread.
    private actor Loader {
        func icon(forFile path: String) -> NSImage? {
            // By now, the item may have been scrolled away.
            Task.isCancelled ? nil : NSWorkspace.shared.icon(forFile: path)
        }
    }
}
