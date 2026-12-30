import Foundation

/// Folders that were scanned before, most recent first.
enum RecentFolders {
    private static let key = "recentFolders"
    private static var paths: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static var all: [URL] {
        paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    static func add(_ url: URL) {
        let path = url.filePath
        UserDefaults.standard.set(Array(([path] + paths.filter { $0 != path }).prefix(5)), forKey: key)
    }
}
