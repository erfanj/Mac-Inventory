import Foundation
import InventoryCore

/// What people have set up for all scans.
enum ScanSettings {
    private static let key = "leftOutFolders"

    /// Folders that scans list, but don't look into, as paths without symbolic links.
    static var leftOutFolders: [String] {
        get { UserDefaults.standard.stringArray(forKey: key) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    /// Where apps keep most of what someone can do without. Asks the disk, which can take a while.
    static var homeFolder: String {
        // The UI tests have a made-up one.
        UserDefaults.standard.string(forKey: "homeFolder") ?? DiskScanner.canonicalPath(NSHomeDirectory())
    }

    /// Where things from a folder or disk go when someone throws them away. Nil if there's no Trash for them, for example
    /// on most servers. Asks the disk, too.
    static func trashFolder(for url: URL) -> String? {
        let (home, folder) = (homeFolder, DiskScanner.canonicalPath(url.filePath))
        if home == folder || home.hasPrefix(folder == "/" ? "/" : folder + "/") { return home + "/.Trash" }
        // Other disks have one of their own.
        let trash = try? FileManager.default.url(
            for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false)
        return trash.map { DiskScanner.canonicalPath($0.filePath) }
    }
}
