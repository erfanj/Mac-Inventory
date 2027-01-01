import Foundation

/// What people have set up for all scans.
enum ScanSettings {
    private static let key = "leftOutFolders"

    /// Folders that scans list, but don't look into, as paths without symbolic links.
    static var leftOutFolders: [String] {
        get { UserDefaults.standard.stringArray(forKey: key) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
