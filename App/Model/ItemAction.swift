import AppKit
import InventoryCore
import SwiftUI

/// Things that can be done with one or more items.
enum ItemAction: CaseIterable, Identifiable {
    case zoomIn, quickLook, open, showInFinder, copyPath, rescan, collect, uncollect, moveToTrash

    var id: Self { self }

    var title: String {
        switch self {
        case .zoomIn: "Zoom In"
        case .quickLook: "Quick Look"
        case .open: "Open"
        case .showInFinder: "Show in Finder"
        case .copyPath: "Copy Path"
        case .rescan: "Scan This Folder Again"
        case .collect: "Add to Collected"
        case .uncollect: "Remove from Collected"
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
        case .collect: "tray.and.arrow.down"
        case .uncollect: "tray.and.arrow.up"
        case .moveToTrash: "trash"
        }
    }
}

/// The menu for some items, wherever they're shown.
struct ItemMenu: View {
    let browser: Browser
    let items: [NodeID]

    private static let groups: [[ItemAction]] = [
        [.zoomIn], [.quickLook, .open, .showInFinder], [.copyPath, .rescan], [.collect, .uncollect, .moveToTrash],
    ]

    var body: some View {
        ForEach(Self.groups, id: \.self) { group in
            Section {
                ForEach(group.filter { browser.isAvailable($0, for: items) }) { action in
                    Button(action.title, systemImage: action.symbol) { browser.perform(action, on: items) }
                }
            }
        }
    }
}

extension Browser {
    func isAvailable(_ action: ItemAction, for items: [NodeID]) -> Bool {
        guard
            let tree, !isPreview, let first = items.first,
            items.allSatisfy({ tree[$0].flags.isDisjoint(with: [.synthetic, .removed]) })
        else { return false }
        let isSingle = items.count == 1
        switch action {
        case .zoomIn: return isSingle && first != displayed && tree.isExpandable(first, opensPackages: true)
        case .quickLook, .copyPath: return true
        // Nobody wants hundreds of windows.
        case .open: return items.count <= 20
        case .showInFinder: return isSingle || items.count <= 1000 && Set(items.map(tree.parent(of:))).count <= 10
        case .rescan:
            return isSingle && canRescan && !tree.isSaved && tree[first].isDirectory
                && tree[first].flags.isDisjoint(with: [.mountPoint, .hardLink])
        case .collect: return items.allSatisfy(tree.canMoveToTrash) && !items.allSatisfy { isCollected($0) }
        case .uncollect: return items.allSatisfy(collected.contains)
        case .moveToTrash: return !isScanning && items.allSatisfy(tree.canMoveToTrash)
        }
    }

    func perform(_ action: ItemAction, on items: [NodeID]) {
        guard let tree, let last = items.last, isAvailable(action, for: items) else { return }
        switch action {
        case .zoomIn: display(last)
        case .quickLook:
            if previewURL == nil {
                let revision = treeRevision
                withFiles(of: [last]) { [self] urls in
                    // The window may show something else by now, or be closed.
                    if revision == treeRevision { previewURL = urls.first }
                }
            } else {
                previewURL = nil
            }
        case .open:
            withFiles(of: items) { urls in
                for url in urls { NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) }
            }
        case .showInFinder: withFiles(of: items) { NSWorkspace.shared.activateFileViewerSelecting($0) }
        case .copyPath:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(items.map(tree.path(of:)).joined(separator: "\n"), forType: .string)
        case .rescan: rescan(last)
        case .collect: collect(items)
        case .uncollect: removeFromCollected(items)
        case .moveToTrash: moveToTrash(items)
        }
    }

    /// Does something with items if they're still there. Otherwise, macOS wouldn't do anything, and wouldn't say so.
    private func withFiles(of items: [NodeID], _ action: @escaping @MainActor ([URL]) -> Void) {
        guard let tree else { return }
        Task {
            let (urls, missing) = await inBackground {
                let scanned = items.map(tree.scannedItem)
                let statuses = ScannedItem.statuses(of: scanned)
                // Many apps replace a file when they save it. It's still the one that people mean.
                return (scanned.map(\.url), zip(scanned, statuses).filter { $1 == .missing }.map(\.0.url))
            }
            guard let first = missing.first else { return action(urls) }
            let isSingle = missing.count == 1
            let title = isSingle
                ? "“\(first.lastPathComponent)” isn’t there any more"
                : "\(missing.count.formatted()) items aren’t there any more"
            let day = target?.date?.formatted(date: .long, time: .omitted) ?? ""
            let message = (isSingle ? "It" : "They") + " may have been moved, renamed or deleted since "
                + (tree.isSaved ? "\(day)." : "the scan.")
            // Scanning a part of an old scan again makes no sense.
            let folder = tree.isSaved
                ? nil : await inBackground { tree.pathBytes(of: tree.unchangedFolder(around: items)) }
            problem = Problem(title: title, message: message, outdatedFolder: folder)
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
