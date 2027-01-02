import AppKit
import InventoryCore

/// Some items that are about to be moved to the Trash, if the person agrees.
struct TrashCandidate {
    let items: [ScannedItem]
    /// The tree that the items are from.
    let treeRevision: Int
    /// The names of the first few.
    let names: [String]
    let size: Int64
    /// Number of files inside. Nil if none of the items is a folder.
    let fileCount: Int?
    /// Whether the scan has looked into every folder. Otherwise, there can be a lot more inside.
    let isComplete: Bool
    /// What else happens, because of where the items are.
    let consequences: Set<FileTree.Consequence>
    /// How much space becomes free, or at least how much. Nil if it would take too long to find out.
    let reclaimable: FreedSpace?
    /// What holds on to some of that space for a while.
    let snapshots: [Snapshot]
    /// How many others have changed since the scan. They stay where they are.
    let changedItems: Int
}

/// Some items that are moved to the Trash in one go, so that they also come back together.
@MainActor
private final class Move {
    /// What should go to the Trash, or has come back from there.
    var items: [ScannedItem]
    /// What's in the Trash, and where it is there.
    var trashed: [(item: ScannedItem, url: URL)] = []
    /// The tree that the items are from.
    let treeRevision: Int

    init(_ items: [ScannedItem], treeRevision: Int) { (self.items, self.treeRevision) = (items, treeRevision) }
}

extension Browser {
    /// Something that stays where it is, because it isn't what the scan has found.
    private typealias ChangedItem = (item: ScannedItem, status: ScannedItem.Status)

    /// Moves items to the Trash. The person is asked first, unless they don't want that.
    func moveToTrash(_ ids: [NodeID]) {
        guard let tree else { return }
        let (revision, treeRevision, space) = (revision, treeRevision, reclaimableSpace)
        guard TrashDialog.isWanted else {
            return moveToTrash(ItemGroup(ids, in: tree).items.map(tree.scannedItem), treeRevision: treeRevision)
        }
        trashTask?.cancel()
        trashTask = Task {
            let (candidate, changed) = await inBackground { () -> (TrashCandidate?, [ChangedItem]) in
                let (items, changed) = Self.check(ItemGroup(ids, in: tree).items.map(tree.scannedItem))
                guard !items.isEmpty else { return (nil, changed) }
                let group = ItemGroup(items.map(\.id), in: tree)
                let hasFolders = group.items.contains { tree[$0].isDirectory }
                // The dialog should come up right away, so there isn't time for a lot of files.
                let reclaimable = space.measure(group.items, in: tree, within: .milliseconds(300))
                let isHeld = reclaimable.map { $0.held > 0 } ?? false
                let candidate = TrashCandidate(
                    items: items, treeRevision: treeRevision, names: group.items.prefix(3).map(tree.name(of:)),
                    size: group.allocated, fileCount: hasFolders ? group.fileCount : nil,
                    isComplete: tree.isComplete(group.items),
                    consequences: Self.consequences(ofTrashing: items, in: tree), reclaimable: reclaimable,
                    snapshots: isHeld ? Snapshot.all(onDiskOf: tree.path(of: group.items[0])) ?? [] : [],
                    changedItems: changed.count)
                return (candidate, changed)
            }
            guard !Task.isCancelled, revision == self.revision else { return }
            if let candidate { trashCandidate = candidate } else { await explain(changed) }
        }
    }

    private nonisolated static func consequences(
        ofTrashing items: [ScannedItem], in tree: FileTree
    ) -> Set<FileTree.Consequence> {
        let home = ScanSettings.homeFolder
        var result = Set(items.compactMap { tree.consequence(ofTrashing: $0.id, home: home) })
        // Desktop and Documents can be in iCloud, too. Asking about thousands of items would take too long.
        let isInCloud = items.prefix(200).contains { item in
            (try? item.url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
        }
        if isInCloud { result.insert(.vanishesElsewhere) }
        return result
    }

    /// Moves items to the Trash without asking.
    func moveToTrash(_ items: [ScannedItem], treeRevision: Int) {
        moveToTrash(Move(items, treeRevision: treeRevision))
    }

    private func moveToTrash(_ move: Move) {
        registerUndo(of: move) { $0.putBack(move) }
        inOrder { [self] in
            // Something else can have taken their place since the scan, or while the dialog was open.
            let checked = await inBackground { [chosen = move.items] in Self.check(chosen) }
            let (items, changed) = checked
            guard !items.isEmpty else {
                forgetUndo(of: move)
                return await explain(changed)
            }

            let (places, error) = await NSWorkspace.shared.moveToTrash(items.map(\.url))
            move.trashed = items.compactMap { item in places[item.url.filePath].map { (item, $0) } }
            if move.trashed.isEmpty { forgetUndo(of: move) }
            var others = items.filter { places[$0.url.filePath] == nil }
            // Where there's no Trash, Finder deletes things after asking, and they can't be put back. But if there was an
            // error, it may be about them.
            if error != nil { others = await inBackground { [others] in Self.check(others).unchanged } }
            let failed = error == nil ? [] : Set(others.map(\.path))

            removeFromTree(identifiers(of: items.filter { !failed.contains($0.path) }, treeRevision: move.treeRevision))
            if let error, !failed.isEmpty {
                problem = Self.problem(with: others, of: items.count, error)
            } else if !changed.isEmpty {
                await explain(changed)
            }
        }
    }

    /// Tells items that are still the ones that were scanned from those that aren't.
    private nonisolated static func check(
        _ items: [ScannedItem]
    ) -> (unchanged: [ScannedItem], changed: [ChangedItem]) {
        let checked = Array(zip(items, ScannedItem.statuses(of: items)))
        return (checked.filter { $0.1 == .same }.map(\.0), checked.filter { $0.1 != .same }.map { ($0.0, $0.1) })
    }

    /// The identifiers that items have now. Some may be missing, because another scan hasn't found them.
    private func identifiers(of items: [ScannedItem], treeRevision: Int) -> [NodeID] {
        guard let tree else { return [] }
        return items.compactMap { item in
            treeRevision == self.treeRevision && tree.hasPlace(for: item.id) ? item.id : tree.node(atPath: item.path)
        }
    }

    /// For example “Movie.mov”, or "3 of 12 items".
    private static func describe(_ names: [String], of count: Int) -> String {
        if count == 1, let name = names.first { return "“\(name)”" }
        return names.count == count
            ? "\(count.formatted()) items" : "\(names.count.formatted()) of \(count.formatted()) items"
    }

    /// Says why items couldn't be moved to the Trash.
    private static func problem(with items: [ScannedItem], of count: Int, _ error: any Error) -> Problem {
        let title = "\(describe(items.map(\.name), of: count)) couldn’t be moved to the Trash"
        guard (error as? CocoaError)?.code == .fileWriteNoPermission else {
            return Problem(title: title, message: error.localizedDescription)
        }
        // For example apps from the App Store. Only Finder can ask for a password and then go on.
        let isSingle = items.count == 1
        let urls = items.map(\.url)
        // It opens a window for each folder.
        let folders = Set(urls.map { $0.deletingLastPathComponent() })
        return Problem(
            title: title,
            message: isSingle
                ? "It’s locked, or it belongs to the system or another user. Finder can still move it, and may ask for an "
                    + "administrator’s password."
                : "They’re locked, or they belong to the system or another user. Finder can still move them, and may ask for "
                    + "an administrator’s password.",
            filesForFinder: urls.count <= 1000 && folders.count <= 10 ? urls : [])
    }

    /// Says why items were left where they are, and offers to scan the folder around them again.
    private func explain(_ changed: [ChangedItem]) async {
        // If they're in the Trash already, someone was faster than the app. Then they only have to go from the list.
        await followTrash()
        func listed() -> [(ChangedItem, NodeID)] {
            changed.compactMap { entry in self.tree?.node(atPath: entry.item.path).map { (entry, $0) } }
        }
        let ids = listed().map(\.1)
        guard let tree, !ids.isEmpty else { return }
        let folder = await inBackground { tree.pathBytes(of: tree.unchangedFolder(around: ids)) }
        let left = listed().map(\.0)
        guard let first = left.first else { return }

        let isSingle = left.count == 1
        let title = isSingle
            ? "“\(first.item.name)” wasn’t moved to the Trash"
            : "\(left.count.formatted()) items weren’t moved to the Trash"
        let errors = left.compactMap { if case .unknown(let number) = $0.status { number } else { nil } }
        if let number = errors.first {
            problem = Problem(title: title, message: String(cString: strerror(number)) + ".")
        } else if left.contains(where: { $0.status == .holdsDisk }) {
            problem = Problem(
                title: title,
                message: isSingle
                    ? "Another disk is mounted inside. Eject that disk first."
                    : "Other disks are mounted inside some of them. Eject those disks first.")
        } else if left.allSatisfy({ $0.status == .missing }) {
            problem = Problem(
                title: title,
                message: isSingle
                    ? "It isn’t there any more. It may have been moved, renamed or deleted since the scan."
                    : "They aren’t there any more. They may have been moved, renamed or deleted since the scan.",
                outdatedFolder: folder)
        } else {
            problem = Problem(
                title: title,
                message: isSingle
                    ? "It has been replaced since the scan. Scan again to see what’s there now."
                    : "They have been replaced, moved or deleted since the scan. Scan again to see what’s there now.",
                outdatedFolder: folder)
        }
    }

    private func putBack(_ move: Move) {
        registerUndo(of: move) { $0.moveToTrash(move) }
        inOrder { [self] in
            // There's nothing if it couldn't be moved to the Trash in the first place.
            guard !move.trashed.isEmpty else { return }
            let trashed = move.trashed
            let obstacles = await inBackground { trashed.map { $0.item.putBack(from: $0.url) } }
            move.items = zip(trashed, obstacles).filter { $0.1 == nil }.map(\.0.item)
            if move.items.isEmpty { forgetUndo(of: move) }
            if let tree, !move.items.isEmpty {
                let ids = move.items.map(\.id)
                if move.treeRevision == treeRevision, ids.allSatisfy(tree.hasPlace) {
                    returnToTree(ids)
                } else {
                    missedPaths += move.items.map(\.path)  // After another scan, they have to be found again.
                }
            }
            let left = zip(trashed, obstacles).filter { $0.1 != nil }.map(\.0.item.name)
            if let obstacle = obstacles.compactMap(\.self).max() {
                problem = obstacle.problem(with: Self.describe(left, of: trashed.count), isSingle: trashed.count == 1)
            }
        }
    }

    /// Moves things to the Trash and back one after another, in the order in which the person wants it.
    private func inOrder(_ move: @escaping @MainActor () async -> Void) {
        let (previous, errand) = (lastMove, Errand("Moving files"))
        lastMove = Task {
            await previous?.value
            await move()
            finishedMoves += 1
            // If this came first, the app would think that the scan may have missed something, and do it twice.
            rescan(aroundPaths: [])
            checkTrash(isChanged: true)
            errand.end(hasFailed: problem != nil)
        }
    }

    /// This can't wait until the move is done. Until then, people in a hurry would undo the one before it. And if this was
    /// called later than the undo manager expects, they could redo only one of several things.
    private func registerUndo(of move: Move, _ action: @escaping @MainActor @Sendable (Browser) -> Void) {
        undoManager?.registerUndo(withTarget: move) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        undoManager?.setActionName("Move to Trash")
    }

    /// Nothing was moved, so there's nothing to undo.
    private func forgetUndo(of move: Move) { undoManager?.removeAllActions(withTarget: move) }
}

/// Where things from a scan go when someone throws them away.
struct TrashFolder: Sendable {
    let path: String
    /// When something was last put there or taken out.
    let date: Date?

    /// Asks the disk, which can take a while.
    init?(for url: URL) {
        guard let path = ScanSettings.trashFolder(for: url) else { return nil }
        self.path = path
        // Apps may always ask about this, even without Full Disk Access.
        date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}

/// Why something couldn't be taken out of the Trash. What people can do something about comes last.
private enum Obstacle: Int, Comparable {
    case isGone, somethingElse, needsPermission

    static func < (first: Obstacle, second: Obstacle) -> Bool { first.rawValue < second.rawValue }

    func problem(with items: String, isSingle: Bool) -> Browser.Problem {
        let title = "\(items) couldn’t be put back"
        let steps = "in Finder: open the Trash, select \(isSingle ? "it" : "them"), and choose File > Put Back."
        return switch self {
        case .isGone:
            Browser.Problem(
                title: title,
                message: isSingle ? "It isn’t in the Trash any more." : "They aren’t in the Trash any more.")
        case .somethingElse: Browser.Problem(title: title, message: "You can still do that " + steps)
        case .needsPermission:
            Browser.Problem(
                title: title,
                message: "Only apps with Full Disk Access can take things out of the Trash. You can also do that "
                    + steps,
                needsFullDiskAccess: true)
        }
    }
}

extension ScannedItem {
    fileprivate var name: String { url.lastPathComponent }

    /// Moves the item from the Trash to where it was. Returns what was in the way if that's not possible.
    fileprivate func putBack(from trashed: URL) -> Obstacle? {
        // Someone may have done that in Finder.
        if self.status() == .same { return nil }
        let status = status(at: trashed)
        if status == .missing || status == .replaced { return .isGone }
        do {
            try FileManager.default.moveItem(at: trashed, to: url)
            return nil
        } catch {
            // macOS protects the Trash, so that apps can't go through what people have thrown away.
            let code = (error as? CocoaError)?.code
            let isForbidden = code == .fileWriteNoPermission || code == .fileReadNoPermission
            return isForbidden && !FullDiskAccess.isGranted ? .needsPermission : .somethingElse
        }
    }
}

extension NSWorkspace {
    /// Moves files to the Trash, and tells where each of them is now, by its old path. Unlike the version of `recycle`
    /// that throws, this also tells which ones were moved if there was a problem with others.
    @MainActor
    fileprivate func moveToTrash(_ urls: [URL]) async -> (places: [String: URL], error: (any Error)?) {
        await withCheckedContinuation { continuation in
            recycle(urls) { moved, error in
                let places = Dictionary(moved.map { ($0.filePath, $1) }, uniquingKeysWith: { first, _ in first })
                continuation.resume(returning: (places, error))
            }
        }
    }
}
