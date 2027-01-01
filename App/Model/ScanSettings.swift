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
}
