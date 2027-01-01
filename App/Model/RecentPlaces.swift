import Foundation

/// Folders that were scanned before and saved scans that were opened, most recent first.
enum RecentPlaces {
    // From when there were only folders.
    private static let key = "recentFolders"
    private static var paths: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    /// Asks the disk which of them are still there, which can take a while.
    static var all: [URL] {
        paths.compactMap { path in
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return nil }
            return URL(filePath: path, directoryHint: isFolder.boolValue ? .isDirectory : .notDirectory)
        }
    }

    static func add(_ url: URL) {
        let path = url.filePath
        UserDefaults.standard.set(Array(([path] + paths.filter { $0 != path }).prefix(5)), forKey: key)
    }
}
