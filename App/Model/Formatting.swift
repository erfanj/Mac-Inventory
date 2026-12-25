import Foundation

extension Int64 {
    /// The size the way Finder writes it, for example "4.2 GB".
    var asFileSize: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

extension URL {
    /// The path as people write it: without percent encoding, and without a slash at the end.
    var filePath: String {
        let path = path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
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
