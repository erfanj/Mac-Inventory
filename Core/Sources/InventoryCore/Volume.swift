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
    }

    /// All volumes that Finder would show, the startup volume first.
    public static func mounted() -> [Volume] {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys, options: .skipHiddenVolumes)
        return (urls ?? []).compactMap(Volume.init).sorted { $0.isStartupVolume && !$1.isStartupVolume }
    }

    private static let keys: [URLResourceKey] = [
        .isVolumeKey, .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey,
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
    }
    #endif
}
