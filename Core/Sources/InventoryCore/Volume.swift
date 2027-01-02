import Foundation

#if canImport(Glibc)
import Glibc
#endif

/// A mounted disk.
public struct Volume: Identifiable, Hashable, Sendable {
    /// How large a disk is, and how much room it has.
    public struct Space: Hashable, Sendable, Codable {
        public var capacity: Int64
        /// What's unused right now.
        public var free: Int64
        /// What Finder calls available. Includes files that macOS deletes by itself when it needs the space.
        public var available: Int64

        public init(capacity: Int64, free: Int64, available: Int64) {
            self.capacity = capacity
            self.free = free
            self.available = available
        }

        /// Some servers don't know how much room they have, and answer with something that can't be.
        var plausible: Space {
            let capacity = min(max(0, capacity), SizeLimit.disk)
            let free = min(max(0, free), capacity)
            return Space(capacity: capacity, free: free, available: min(max(free, available), capacity))
        }
    }

    public let url: URL
    public let name: String
    public let space: Space
    /// Whether it's a folder of a server. `space` is that of the whole disk there, which can have other folders as well.
    public let isOnServer: Bool

    public var id: URL { url }
    public var isStartupVolume: Bool { url.path == "/" }

    #if canImport(Darwin)
    /// Returns nil if the location isn't the top level of a volume.
    public init?(url: URL) {
        var url = url
        url.removeAllCachedResourceValues()
        // The rest takes longer, and most of the time it isn't needed.
        guard
            (try? url.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true,
            let values = try? url.resourceValues(forKeys: Set(Self.keys)),
            let capacity = values.volumeTotalCapacity, capacity > 0
        else { return nil }
        self.url = url
        name = values.volumeLocalizedName ?? url.lastPathComponent
        space = Space(
            capacity: Int64(capacity), free: Int64(values.volumeAvailableCapacity ?? 0),
            available: values.volumeAvailableCapacityForImportantUsage ?? 0
        ).plausible
        isOnServer = values.volumeIsLocal == false
    }

    private static let keys: [URLResourceKey] = [
        .isVolumeKey, .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey, .volumeIsLocalKey,
    ]
    #else
    /// Returns nil if the location isn't the top level of a volume.
    public init?(url: URL) {
        var (folder, parent, info) = (stat(), stat(), statvfs())
        guard
            stat(url.path, &folder) == 0, stat(url.appendingPathComponent("..").path, &parent) == 0,
            folder.st_dev != parent.st_dev || folder.st_ino == parent.st_ino, statvfs(url.path, &info) == 0,
            info.f_blocks > 0
        else { return nil }
        func bytes(_ blocks: fsblkcnt_t) -> Int64 { Int64(clamping: UInt64(blocks) &* UInt64(info.f_frsize)) }
        self.url = url
        name = url.lastPathComponent
        space = Space(
            capacity: bytes(info.f_blocks), free: bytes(info.f_bfree), available: bytes(info.f_bavail)
        ).plausible
        isOnServer = false
    }
    #endif
}

// None of this waits for a disk, so it works even if a server doesn't answer any more.
extension Volume {
    /// Where disks are mounted right now, including hidden ones and those of servers, as the bytes the file system uses.
    static func mountPoints() -> [[UInt8]] {
        #if canImport(Darwin)
        // Folders like /Users are really on another part of the startup disk, and only seem to be at the top.
        let data = Array("/System/Volumes/Data/".utf8)
        return mountedDisks().map { disk in
            let path = disk.path
            return path.starts(with: data) ? Array(path[(data.count - 1)...]) : path
        }
        #else
        // Spaces and a few other characters are written as three octal digits after a backslash.
        let table = (try? String(contentsOfFile: "/proc/self/mounts", encoding: .utf8)) ?? ""
        return table.split(separator: "\n").compactMap { line in
            line.split(separator: " ").dropFirst().first.map { Array($0.replacing("\\040", with: " ").utf8) }
        }
        #endif
    }

    #if canImport(Darwin)
    /// The top levels of all disks that Finder would show, the startup disk first.
    public static func visibleMountPoints() -> [URL] {
        mountedDisks().filter { $0.f_flags & UInt32(MNT_DONTBROWSE) == 0 }
            .map { URL(filePath: String(decoding: $0.path, as: UTF8.self), directoryHint: .isDirectory) }
            .sorted { $0.path == "/" && $1.path != "/" }
    }

    private static func mountedDisks() -> [statfs] {
        // More can come up between the two calls.
        var disks = Array(repeating: statfs(), count: Int(max(getfsstat(nil, 0, MNT_NOWAIT), 0)) + 8)
        let count = getfsstat(&disks, Int32(disks.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        return Array(disks.prefix(Int(max(count, 0))))
    }
    #endif
}

#if canImport(Darwin)
extension statfs {
    /// Where the disk is mounted.
    fileprivate var path: [UInt8] { withUnsafeBytes(of: f_mntonname) { Array($0.prefix { $0 != 0 }) } }
}
#endif
