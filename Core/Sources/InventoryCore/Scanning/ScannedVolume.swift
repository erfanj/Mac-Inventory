import Foundation

#if canImport(Darwin)
import Darwin
#endif

/// The volume that a scan takes place on.
struct ScannedVolume: Sendable {
    /// Whether it belongs to this Mac. Otherwise it's on a server.
    var isLocal = true
    var isReadOnly = false
    /// Whether macOS runs from it.
    var isStartupVolume = false
    /// Whether every file keeps its number for good. On USB sticks and memory cards (FAT and exFAT), only folders do.
    var hasLastingNumbers = true
    /// Whether files can share their data with copies of them and with snapshots. If not, every file's space is its own.
    var sharesData = true
    /// Whether folders can have several names. Only HFS+ has that, and only for Time Machine's old backups.
    var linksFolders = false
    /// Tells volumes with the same name apart. Nil if this one doesn't have an identifier.
    var identifier: String?
}

extension ScannedVolume {
    /// Asks the disk, which can take a while.
    init(containing path: String) {
        self.init()
        #if canImport(Darwin)
        var info = statfs()
        if statfs(path, &info) == 0 {
            isLocal = info.f_flags & UInt32(MNT_LOCAL) != 0
            isReadOnly = info.f_flags & UInt32(MNT_RDONLY) != 0
            isStartupVolume = info.f_flags & UInt32(MNT_ROOTFS) != 0
            linksFolders = withUnsafeBytes(of: info.f_fstypename) { $0.starts(with: Array("hfs".utf8) + [0]) }
        }
        let url = URL(filePath: path, directoryHint: .isDirectory)
        let values = try? url.resourceValues(
            forKeys: [.volumeSupportsPersistentIDsKey, .volumeSupportsFileCloningKey, .volumeUUIDStringKey])
        hasLastingNumbers = values?.volumeSupportsPersistentIDs != false
        sharesData = isLocal && values?.volumeSupportsFileCloning != false
        identifier = values?.volumeUUIDString
        #endif
    }

    /// Whether items can be moved to the Trash. Servers don't have one: they would delete the item for good.
    var hasTrash: Bool { isLocal && (!isReadOnly || isStartupVolume) }

    /// Whether a file is on the part of the startup disk that only updates of macOS change.
    ///
    /// The startup disk has two volumes that look like one: this part, and another one for everything else. So that no
    /// number exists twice, macOS has set aside a range for each. (`UNIFIED_ID_SPACE_MARK` in Apple's description of
    /// the file system.)
    func isSealed(_ fileID: UInt64) -> Bool { isStartupVolume && fileID >= 0x0800_0000_0000_0000 }
}
