import AppKit
import InventoryCore
import UniformTypeIdentifiers

/// The icons that Finder shows.
@MainActor
enum FileIcons {
    private static var byKind: [String: NSImage] = [:]

    static func icon(for id: NodeID, in tree: FileTree) -> NSImage {
        let node = tree[id]
        if node.flags.contains(.synthetic) { return NSWorkspace.shared.icon(for: .volume) }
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
}
