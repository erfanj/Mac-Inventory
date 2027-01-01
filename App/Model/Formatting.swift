import Foundation
import InventoryCore

extension Int64 {
    /// The size the way Finder writes it, for example "4.2 GB".
    var asFileSize: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }

    /// How much more or less something needs, for example "+4.2 GB" or "−80 MB".
    var asSignedFileSize: String {
        (self > 0 ? "+" : self < 0 ? "−" : "") + Int64(clamping: magnitude).asFileSize
    }

    /// Whether it's so much of another size that the difference doesn't matter to a person.
    func isNearlyAll(of size: Int64) -> Bool { Double(self) >= Double(size) * 0.98 }
}

extension FileTree {
    /// Why nobody knows how large a folder is. Otherwise, people would take it for an empty one.
    func reasonForUnknownSize(of id: NodeID) -> String? {
        let node = self[id]
        if node.flags.contains(.leftOut) { return "Left out" }
        if node.flags.contains(.mountPoint) { return "Other disk" }
        return node.flags.contains(.unreadable) && node.logical == 0 ? "Not readable" : nil
    }

    /// The size of an item, or why it isn't known.
    func sizeText(of id: NodeID, metric: SizeMetric) -> String {
        reasonForUnknownSize(of: id) ?? self[id].size(metric).asFileSize
    }
}

extension Int {
    /// For example "1 file" or "2,503 files".
    var asFileCount: String { self == 1 ? "1 file" : "\(formatted()) files" }

    /// For example "1 item" or "12 items".
    var asItemCount: String { self == 1 ? "1 item" : "\(formatted()) items" }
}

extension URL {
    /// The path as people write it: without percent encoding, and without a slash at the end.
    var filePath: String {
        let path = path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Asks the disk, which can take a while.
    var isFolder: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
}

/// Runs work that would take too long for the main thread. Cancelling the current task cancels the work, too.
func inBackground<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    let task = Task.detached(priority: .userInitiated, operation: work)
    return await withTaskCancellationHandler {
        await task.value
    } onCancel: {
        task.cancel()
    }
}
