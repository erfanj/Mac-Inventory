import AppKit
import InventoryCore
import SwiftUI
import UniformTypeIdentifiers

/// The icon of an item.
struct FileIcon: View {
    let id: NodeID
    let tree: FileTree
    let size: CGFloat

    var body: some View {
        Image(nsImage: FileIcons.icon(for: id, in: tree))
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

/// The icons that Finder shows.
@MainActor
enum FileIcons {
    private static var byKind: [String: NSImage] = [:]
    private static let freeSpace = symbol("square.dashed")
    private static let otherSpace = symbol("gearshape")

    static func icon(for id: NodeID, in tree: FileTree) -> NSImage {
        let node = tree[id]
        if node.flags.contains(.synthetic) { return tree.kind(of: id).isFreeSpace ? freeSpace : otherSpace }
        // Apps have an icon of their own, and so do folders like Library or Downloads.
        if node.isDirectory { return NSWorkspace.shared.icon(forFile: tree.path(of: id)) }

        // For files, the type is enough. That's much faster, and it doesn't touch the file.
        let kind = tree.kind(of: id)
        let key = kind.fileExtension.isEmpty ? kind.name : kind.fileExtension
        if let icon = byKind[key] { return icon }
        let type: UTType? =
            if node.flags.contains(.symbolicLink) {
                .symbolicLink
            } else if kind.fileExtension.isEmpty {
                kind.category == .apps ? .unixExecutable : .data
            } else {
                UTType(filenameExtension: kind.fileExtension)
            }
        let icon = NSWorkspace.shared.icon(for: type ?? .data)
        byKind[key] = icon
        return icon
    }

    private static func symbol(_ name: String) -> NSImage {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        return image?.withSymbolConfiguration(.init(hierarchicalColor: .secondaryLabelColor)) ?? NSImage()
    }
}
