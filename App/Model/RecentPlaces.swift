import Foundation

/// Folders that were scanned before and saved scans that were opened, most recent first.
enum RecentPlaces {
    struct Item: Sendable, Identifiable {
        let url: URL
        /// What Finder calls it.
        let name: String

        var id: URL { url }

        /// Asks the disk, which can take a while. Nil if it isn't there any more.
        init?(path: String) {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return nil }
            url = URL(filePath: path, directoryHint: isFolder.boolValue ? .isDirectory : .notDirectory)
            name = FileManager.default.displayName(atPath: path)
        }
    }

    // From when there were only folders.
    private static let key = "recentFolders"

    static var paths: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func add(_ url: URL) {
        let path = url.filePath
        UserDefaults.standard.set(Array(([path] + paths.filter { $0 != path }).prefix(5)), forKey: key)
    }
}
