import AppKit
import InventoryCore
import SwiftUI

/// Things that can be done with an item.
enum ItemAction: CaseIterable, Identifiable {
    case zoomIn, quickLook, open, showInFinder, copyPath, rescan, moveToTrash

    var id: Self { self }

    var title: String {
        switch self {
        case .zoomIn: "Zoom In"
        case .quickLook: "Quick Look"
        case .open: "Open"
        case .showInFinder: "Show in Finder"
        case .copyPath: "Copy Path"
        case .rescan: "Scan This Folder Again"
        case .moveToTrash: "Move to Trash…"
        }
    }

    var symbol: String {
        switch self {
        case .zoomIn: "plus.magnifyingglass"
        case .quickLook: "eye"
        case .open: "arrow.up.forward.app"
        case .showInFinder: "folder"
        case .copyPath: "document.on.document"
        case .rescan: "arrow.clockwise"
        case .moveToTrash: "trash"
        }
    }
}

/// The menu for an item, wherever it's shown.
struct ItemMenu: View {
    let browser: Browser
    let id: NodeID

    private static let groups: [[ItemAction]] = [
        [.zoomIn], [.quickLook, .open, .showInFinder], [.copyPath, .rescan], [.moveToTrash],
    ]

    var body: some View {
        ForEach(Self.groups, id: \.self) { group in
            Section {
                ForEach(group.filter { browser.isAvailable($0, for: id) }) { action in
                    Button(action.title, systemImage: action.symbol) { browser.perform(action, on: id) }
                }
            }
        }
    }
}

extension Browser {
    func isAvailable(_ action: ItemAction, for id: NodeID) -> Bool {
        guard let tree, !isPreview, tree[id].flags.isDisjoint(with: [.synthetic, .removed]) else { return false }
        switch action {
        case .zoomIn: return id != displayed && tree.isExpandable(id, opensPackages: true)
        case .quickLook, .open, .showInFinder, .copyPath: return true
        case .rescan: return canRescan && tree[id].isDirectory && !tree[id].flags.contains(.mountPoint)
        case .moveToTrash: return !isScanning && tree.canMoveToTrash(id)
        }
    }

    func perform(_ action: ItemAction, on id: NodeID) {
        guard let tree, isAvailable(action, for: id) else { return }
        let url = tree.url(of: id)
        switch action {
        case .zoomIn: display(id)
        case .quickLook: previewURL = previewURL == nil ? url : nil
        case .open: NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
        case .showInFinder: NSWorkspace.shared.activateFileViewerSelecting([url])
        case .copyPath:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tree.path(of: id), forType: .string)
        case .rescan: rescan(id)
        case .moveToTrash: moveToTrash(id)
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "Choose a folder or disk to scan."
        panel.prompt = "Scan"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }
}
