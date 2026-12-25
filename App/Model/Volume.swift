import AppKit
import OSLog

/// A mounted disk.
struct Volume: Identifiable, Hashable {
    let url: URL
    let name: String
    let capacity: Int64
    /// Space that is unused right now.
    let free: Int64
    /// What Finder calls available. Includes files that macOS deletes by itself when it needs the space.
    let available: Int64
    let icon: NSImage

    var id: URL { url }
    var isStartupVolume: Bool { url.filePath == "/" }

    /// Returns nil if the location isn't the top level of a volume.
    init?(url: URL) {
        let start = ContinuousClock.now  // TEMP
        defer {  // TEMP
            let time = "\(start.duration(to: .now))\(Thread.isMainThread ? " on the main thread" : "")"
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "", category: "volume").debug(
                "TEMP looked up volume in \(time, privacy: .public)")
        }
        var url = url
        url.removeAllCachedResourceValues()
        // The rest takes longer, and most of the time it isn't needed.
        guard
            (try? url.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true,
            let values = try? url.resourceValues(forKeys: Set(Self.keys)),
            let capacity = values.volumeTotalCapacity, capacity > 0
        else { return nil }
        self.url = url
        self.capacity = Int64(capacity)
        name = values.volumeLocalizedName ?? url.lastPathComponent
        free = Int64(values.volumeAvailableCapacity ?? 0)
        available = max(free, values.volumeAvailableCapacityForImportantUsage ?? 0)
        icon = NSWorkspace.shared.icon(forFile: url.filePath)
    }

    /// All volumes that Finder would show, the startup volume first.
    static func mounted() -> [Volume] {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys, options: .skipHiddenVolumes)
        return (urls ?? []).compactMap(Volume.init).sorted { $0.isStartupVolume && !$1.isStartupVolume }
    }

    private static let keys: [URLResourceKey] = [
        .isVolumeKey, .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey,
    ]
}
