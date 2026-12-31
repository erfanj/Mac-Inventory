import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Finds out how much space deleting something would really free.
///
/// Copies made with Finder and local Time Machine snapshots share their data with the original. As long as one of
/// them is left, that data stays on disk. The same goes for a file that also has a name somewhere else (a hard link).
public enum ReclaimableSpace {
    /// Adds up all files inside an item. Returns nil if the disk can't tell, if that takes too long, or if the task is
    /// cancelled.
    ///
    /// This asks the file system about every single file, so call it in the background and only for one item.
    public static func measure(_ id: NodeID, in tree: FileTree, within limit: Duration? = nil) -> Int64? {
        let clock = ContinuousClock()
        let end = limit.map { clock.now + $0 }
        let namesInTrash = tree.namesInTrash(with: id)
        var total: Int64 = 0
        var isComplete = true
        tree.visitFiles(in: id, opensPackages: true) { index, node in
            guard isComplete, node.allocated > 0 else { return }
            isComplete = !Task.isCancelled && end.map { clock.now < $0 } ?? true
            guard isComplete else { return }
            let path = (tree.pathBytes(of: NodeID(index)) + [0]).map { CChar(bitPattern: $0) }
            // As long as a file has another name, nothing becomes free.
            if node.flags.contains(.severalNames), linkCount(atPath: path) > namesInTrash[node.fileID] ?? 0 { return }
            guard let size = privateSize(atPath: path, allocated: node.allocated) else {
                isComplete = false
                return
            }
            total += size
        }
        return isComplete ? total : nil
    }

    /// How many names a file has now.
    private static func linkCount(atPath path: [CChar]) -> Int {
        var info = stat()
        return lstat(path, &info) == 0 ? Int(info.st_nlink) : 0
    }

    /// The part of a file's size that it doesn't share with copies or snapshots.
    private static func privateSize(atPath path: [CChar], allocated: Int64) -> Int64? {
        #if canImport(Darwin)
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // The answer is a 4 byte length followed directly by an 8 byte size.
        let reply = UnsafeMutableRawBufferPointer.allocate(byteCount: 16, alignment: 8)
        defer { reply.deallocate() }
        let options = UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED)
        if getattrlist(path, &request, reply.baseAddress!, reply.count, options) == 0 {
            guard reply.loadUnaligned(as: UInt32.self) >= 12 else { return nil }
            return Int64(reply.loadUnaligned(fromByteOffset: 4, as: off_t.self))
        }
        switch errno {
        case ENOENT, ENOTDIR: return 0  // It's already gone.
        case EINVAL, ENOTSUP: return allocated  // Only APFS lets files share data.
        default: return nil
        }
        #else
        return allocated
        #endif
    }
}
