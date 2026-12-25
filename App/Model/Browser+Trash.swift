import AppKit
import InventoryCore

extension Browser {
    func canMoveToTrash(_ id: NodeID) -> Bool {
        guard let tree, id != .root, tree[id].flags.isDisjoint(with: [.systemProtected, .mountPoint]) else { return false }
        // Most of macOS is on a volume that can't be changed. Servers don't have a Trash: they would delete the
        // item for good.
        let values = try? tree.url(of: id).resourceValues(forKeys: [.volumeIsReadOnlyKey, .volumeIsLocalKey])
        return values?.volumeIsReadOnly == false && values?.volumeIsLocal != false
    }

    func moveToTrash(_ id: NodeID) {
        if let tree { moveToTrash(tree.url(of: id), path: tree.path(of: id)) }
    }

    private func moveToTrash(_ url: URL, path: String) {
        Task {
            do {
                let moved = try await NSWorkspace.shared.recycle([url])
                guard let removal = removeFromTree(path: path), let trashed = moved.values.first else { return }
                let revision = scanRevision
                registerUndo { $0.putBack(removal, from: trashed, to: url, path: path, revision: revision) }
            } catch {
                problem = Problem(
                    title: "“\(url.lastPathComponent)” couldn’t be moved to the Trash",
                    message: error.localizedDescription)
            }
        }
    }

    private func putBack(
        _ removal: FileTree.Removal, from trashed: URL, to original: URL, path: String, revision: Int
    ) {
        do {
            try FileManager.default.moveItem(at: trashed, to: original)
        } catch {
            problem = Problem(
                title: "“\(original.lastPathComponent)” couldn’t be put back",
                message: "You can still do that in Finder: open the Trash, select it, and choose File > Put Back.")
            return
        }
        registerUndo { $0.moveToTrash(original, path: path) }
        // If there was another scan, the item has to be found again.
        if revision == scanRevision { returnToTree(removal) } else { rescan() }
    }

    private func registerUndo(_ action: @escaping @MainActor @Sendable (Browser) -> Void) {
        undoManager?.registerUndo(withTarget: self) { browser in MainActor.assumeIsolated { action(browser) } }
        undoManager?.setActionName("Move to Trash")
    }
}
