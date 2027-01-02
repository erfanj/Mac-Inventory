import Foundation

#if canImport(Darwin)
import Darwin
#endif

/// What a disk looked like at some time in the past, for example an hour ago.
///
/// Keeping it costs next to nothing, because it shares its data with the files that are still there. But if one of them
/// is deleted, its space only becomes free once the snapshot is gone as well.
public struct Snapshot: Sendable, Hashable {
    public enum Kind: Sendable {
        /// Time Machine makes one of these every hour, on every disk that it backs up. macOS deletes them by itself: after a
        /// day, or when it needs the space.
        case local
        /// One of the backups on a disk that Time Machine backs up to. It stays there for months, until that disk is full.
        case backup
        /// From macOS itself, or from another app that makes backups.
        case other
    }

    public let name: String

    public init(name: String) { self.name = name }

    /// Nothing else than the name tells.
    public var kind: Kind {
        guard name.hasPrefix("com.apple.TimeMachine.") else { return .other }
        return name.hasSuffix(".backup") ? .backup : .local
    }

    /// The snapshots of the disk that something is on. Returns nil if there's no way to tell.
    public static func all(onDiskOf path: String) -> [Snapshot]? {
        #if canImport(Darwin)
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        let folder = withUnsafeBytes(of: &info.f_mntonname) { mountPoint in
            open(mountPoint.baseAddress!.assumingMemoryBound(to: CChar.self), O_RDONLY)
        }
        guard folder >= 0 else { return nil }
        defer { close(folder) }

        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
        // With this, the function that usually reads folders lists snapshots. That's what `fs_snapshot_list` does.
        let options: UInt64 = 0x40  // FSOPT_LIST_SNAPSHOT
        var snapshots: [Snapshot] = []
        var buffer = [UInt8](repeating: 0, count: 32_768)
        while true {
            let count = getattrlistbulk(folder, &request, &buffer, buffer.count, options)
            guard count > 0 else { return count == 0 ? snapshots : nil }
            buffer.withUnsafeBytes { bytes in
                var start = 0
                for _ in 0..<count {
                    // The length of the entry, what the disk knows about it, and where its name is.
                    let place = start + 4 + MemoryLayout<attribute_set_t>.size
                    let offset = Int(bytes.loadUnaligned(fromByteOffset: place, as: attrreference_t.self).attr_dataoffset)
                    let name = bytes.baseAddress! + place + offset
                    snapshots.append(Snapshot(name: String(cString: name.assumingMemoryBound(to: CChar.self))))
                    start += Int(bytes.loadUnaligned(fromByteOffset: start, as: UInt32.self))
                }
            }
        }
        #else
        return nil
        #endif
    }
}
