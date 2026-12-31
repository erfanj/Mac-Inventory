import AppKit
import InventoryCore

/// Something that is about to be moved to the Trash, if the person agrees.
struct TrashCandidate {
    let item: ScannedItem
    let name: String
    let size: Int64
    /// Number of files inside. Nil if it isn't a folder.
    let fileCount: Int?
    /// How much space becomes free, or at least how much. Nil if it would take too long to find out.
    let reclaimable: Int64?
}

extension Browser {
    /// Moves an item to the Trash. The person is asked first, unless they don't want that.
    func moveToTrash(_ id: NodeID) {
        guard let tree else { return }
        let item = tree.scannedItem(id)
        guard TrashDialog.isWanted else { return moveToTrash(item) }

        let revision = revision
        let known = reclaimable.flatMap { $0.id == id && $0.revision == revision ? $0.bytes : nil }
        trashTask?.cancel()
        trashTask = Task {
            let (status, reclaimable) = await inBackground { () -> (ScannedItem.Status, Int64?) in
                let status = item.status()
                guard status == .same else { return (status, nil) }
                // The dialog should come up right away, so there isn't time for a lot of files.
                return (status, known ?? ReclaimableSpace.measure(id, in: tree, within: .milliseconds(300)))
            }
            guard !Task.isCancelled, revision == self.revision else { return }
            guard status == .same else { return await explain(status, of: item) }
            let node = tree[id]
            trashCandidate = TrashCandidate(
                item: item, name: tree.name(of: id), size: node.allocated,
                fileCount: node.isDirectory ? Int(node.fileCount) : nil, reclaimable: reclaimable)
        }
    }

    /// Moves an item to the Trash without asking.
    func moveToTrash(_ item: ScannedItem) {
        Task {
            // Something else can have taken its place since the scan, or while the dialog was open.
            let status = await inBackground { item.status() }
            guard status == .same else { return await explain(status, of: item) }
            do {
                let moved = try await NSWorkspace.shared.recycle([item.url])
                guard let id = removeFromTree(path: item.path), let trashed = moved.values.first else { return }
                let revision = scanRevision
                registerUndo { $0.putBack(item, as: id, from: trashed, revision: revision) }
            } catch {
                problem = Problem(
                    title: "“\(item.name)” couldn’t be moved to the Trash", message: error.localizedDescription)
            }
        }
    }

    /// Says why an item was left where it is, and offers to scan the folder around it again.
    private func explain(_ status: ScannedItem.Status, of item: ScannedItem) async {
        guard let tree, let id = tree.node(atPath: item.path) else { return }
        let folder = await inBackground { tree.pathBytes(of: tree.unchangedFolder(around: id)) }
        // If it's gone from the list as well, it's in the Trash already. Someone was faster than the app.
        guard self.tree?.node(atPath: item.path) != nil else { return }
        let title = "“\(item.name)” wasn’t moved to the Trash"
        switch status {
        case .same: break
        case .replaced:
            problem = Problem(
                title: title, message: "It has been replaced since the scan. Scan again to see what’s there now.",
                outdatedFolder: folder)
        case .missing:
            problem = Problem(
                title: title,
                message: "It isn’t there any more. It may have been moved, renamed or deleted since the scan.",
                outdatedFolder: folder)
        case .unknown(let number):
            problem = Problem(title: title, message: String(cString: strerror(number)) + ".")
        }
    }

    private func putBack(_ item: ScannedItem, as id: NodeID, from trashed: URL, revision: Int) {
        let title = "“\(item.name)” couldn’t be put back"
        guard item.status(at: trashed) == .same else {
            problem = Problem(title: title, message: "It isn’t in the Trash any more.")
            return
        }
        do {
            try FileManager.default.moveItem(at: trashed, to: item.url)
        } catch {
            problem = Problem(
                title: title,
                message: "You can still do that in Finder: open the Trash, select it, and choose File > Put Back.")
            return
        }
        registerUndo { $0.moveToTrash(item) }
        // If there was another scan, the item has to be found again.
        if revision == scanRevision { returnToTree(id) } else { rescan() }
    }

    private func registerUndo(_ action: @escaping @MainActor @Sendable (Browser) -> Void) {
        undoManager?.registerUndo(withTarget: self) { browser in MainActor.assumeIsolated { action(browser) } }
        undoManager?.setActionName("Move to Trash")
    }
}

extension ScannedItem {
    fileprivate var name: String { url.lastPathComponent }
}
