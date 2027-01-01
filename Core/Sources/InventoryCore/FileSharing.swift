import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// What a file shares with others, so that deleting it alone frees less than its size.
struct FileSharing: Equatable {
    /// How many names the file has. As long as one of them is left, nothing becomes free.
    var names = 1
    /// The part of its space that no other file needs.
    var own: Int64
    /// The part of `own` that snapshots keep, or could keep. Only the disk's list of snapshots tells whether there are any.
    var held: Int64 = 0
    /// How many exact copies there are, including the file itself. They all use the same space, and it only becomes free
    /// when the last of them is deleted.
    var copies = 1
    /// Copies of the same file have the same number.
    var copyID: UInt64 = 0
}

extension FileSharing {
    /// Draws the conclusions from what the disk says about a file.
    ///
    /// - Parameters:
    ///   - allocated: The space that the file takes up.
    ///   - exclusive: The part of it that neither another file nor a snapshot needs.
    ///   - flags: The file's `EF_` flags.
    ///   - copies: The number of exact copies. Nil if this version of macOS doesn't count them.
    init(names: Int = 1, allocated: Int64, exclusive: Int64, flags: UInt64, copies: Int?, copyID: UInt64) {
        let (mayShare, sharesAll) = (flags & 0x1 != 0, flags & 0x40 != 0)
        // A damaged disk can say anything.
        let exclusive = min(max(exclusive, 0), allocated)
        self.names = names
        if copies == 0 {
            // macOS compresses many apps, and the disk keeps what's left of their files in another place than usual. But
            // it only looks at the usual one, so it says that nothing of such a file is exclusive, and can't count copies.
            own = sharesAll ? 0 : allocated
            held = own
        } else if !mayShare {
            // What isn't exclusive then is in a snapshot.
            own = allocated
            held = allocated - exclusive
        } else if let copies, copies > 1 {
            (own, self.copies, self.copyID) = (0, copies, copyID)
        } else {
            // This was copied once, and then one of the two was changed or deleted. The rest can be in the other one or in a
            // snapshot, and there's no way to tell.
            own = exclusive
        }
    }

    /// Asks the disk about a file. Returns nil if it can't tell.
    ///
    /// - Parameter sharesData: Whether files can share data on this disk. If not, it's only about their names.
    init?(path: UnsafePointer<CChar>, allocated: Int64, sharesData: Bool) {
        #if canImport(Darwin)
        if sharesData {
            var (answer, error) = Self.ask(path, allocated, countsCopies: true)
            if error == EINVAL {
                // Versions of macOS that can't count copies refuse to answer at all when they're asked for it.
                (answer, error) = Self.ask(path, allocated, countsCopies: false)
            }
            if let answer {
                self = answer
                return
            }
            // Only APFS lets files share data, and the file may be gone. Everything else is a real problem.
            guard [EINVAL, ENOTSUP, ENOENT, ENOTDIR].contains(error) else { return nil }
        }
        #endif
        var info = stat()
        if lstat(path, &info) == 0 {
            self.init(names: Int(info.st_nlink), own: allocated)
        } else if errno == ENOENT || errno == ENOTDIR {
            self.init(names: 0, own: 0)
        } else {
            return nil
        }
    }

    #if canImport(Darwin)
    private static func ask(
        _ path: UnsafePointer<CChar>, _ allocated: Int64, countsCopies: Bool
    ) -> (answer: FileSharing?, error: Int32) {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        request.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT)
        let copyCount = attrgroup_t(0x1000)  // ATTR_CMNEXT_CLONE_REFCNT isn't in every SDK.
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) | attrgroup_t(ATTR_CMNEXT_CLONEID)
            | attrgroup_t(ATTR_CMNEXT_EXT_FLAGS) | (countsCopies ? copyCount : 0)
        let options = UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED)
        return withUnsafeTemporaryAllocation(byteCount: 64, alignment: 8) { reply in
            guard getattrlist(path, &request, reply.baseAddress!, reply.count, options) == 0 else { return (nil, errno) }
            // First comes the length, and then what the disk knows. After that, only that follows, without any gaps.
            let returned = reply.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
            var offset = 4 + MemoryLayout<attribute_set_t>.size
            func next<T: BitwiseCopyable>(_ isThere: Bool, as type: T.Type) -> T? {
                guard isThere else { return nil }
                defer { offset += MemoryLayout<T>.size }
                return reply.loadUnaligned(fromByteOffset: offset, as: type)
            }
            func has(_ attribute: attrgroup_t) -> Bool { returned.forkattr & attribute != 0 }
            let names = next(returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0, as: UInt32.self)
            let exclusive = next(has(attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)), as: off_t.self)
            let copyID = next(has(attrgroup_t(ATTR_CMNEXT_CLONEID)), as: UInt64.self)
            let flags = next(has(attrgroup_t(ATTR_CMNEXT_EXT_FLAGS)), as: UInt64.self)
            let copies = next(has(copyCount), as: UInt32.self)
            let nameCount = names.map(Int.init) ?? 1
            guard let exclusive, let flags else { return (FileSharing(names: nameCount, own: allocated), 0) }
            let answer = FileSharing(
                names: nameCount, allocated: allocated, exclusive: Int64(exclusive), flags: flags,
                copies: copies.map(Int.init), copyID: copyID ?? 0)
            return (answer, 0)
        }
    }
    #endif
}
