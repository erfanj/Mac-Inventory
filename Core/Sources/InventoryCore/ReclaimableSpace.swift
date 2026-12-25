#if canImport(Darwin)
import Darwin

/// Finds out how much space deleting something would really free.
///
/// Copies made with Finder and local Time Machine snapshots share their data with the original. As long as one of
/// them is left, that data stays on disk.
public enum ReclaimableSpace {
    /// Adds up all files inside an item. Returns nil if the file system can't tell or the task is cancelled.
    ///
    /// This asks the file system about every single file, so call it in the background and only for one item.
    public static func measure(_ id: NodeID, in tree: FileTree) -> Int64? {
        var total: Int64 = 0
        var isComplete = true
        tree.visitFiles(in: id, opensPackages: true) { index, node in
            guard isComplete, node.allocated > 0 else { return }
            guard !Task.isCancelled, let size = privateSize(atPath: tree.pathBytes(of: NodeID(index))) else {
                isComplete = false
                return
            }
            total += size
        }
        return isComplete ? total : nil
    }

    private static func privateSize(atPath path: [UInt8]) -> Int64? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // The answer is a 4 byte length followed directly by an 8 byte size.
        let reply = UnsafeMutableRawBufferPointer.allocate(byteCount: 16, alignment: 8)
        defer { reply.deallocate() }
        let status = (path + [0]).withUnsafeBufferPointer { path in
            path.withMemoryRebound(to: CChar.self) {
                getattrlist(
                    $0.baseAddress!, &request, reply.baseAddress!, reply.count,
                    UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED))
            }
        }
        guard status == 0, reply.loadUnaligned(as: UInt32.self) >= 12 else { return nil }
        return Int64(reply.loadUnaligned(fromByteOffset: 4, as: off_t.self))
    }
}
#endif
