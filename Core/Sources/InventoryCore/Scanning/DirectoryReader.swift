import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// One directory entry as the file system describes it.
struct EntryAttributes {
    enum FileType { case file, directory, symbolicLink, other }

    var type = FileType.other
    var fileID: UInt64 = 0
    var allocated: Int64 = 0
    var logical: Int64 = 0
    var modified: Int64 = 0
    /// How many names it has.
    var linkCount: UInt32 = 1
    var permissions: UInt32 = 0
    var isMountPoint = false
    var isCloudOnly = false
    var isSystemProtected = false
}

/// Collects the contents of one folder in memory private to a thread, until the folder is complete.
struct DirectoryListing {
    private(set) var entries: ContiguousArray<LiveTree.Entry> = []
    private(set) var names: ContiguousArray<UInt8> = []
    private(set) var directoryCount = 0
    private(set) var allocated: Int64 = 0
    private(set) var logical: Int64 = 0
    private(set) var fileCount: Int64 = 0
    /// Positions in `entries` of files with several names, whose size may already have been counted.
    private(set) var linked: [Int] = []
    private var kinds: KindLookup
    private let volume: ScannedVolume
    private let limits: (allocated: SizeLimit, logical: SizeLimit)

    init(registry: KindRegistry, volume: ScannedVolume, limits: (allocated: SizeLimit, logical: SizeLimit)) {
        kinds = KindLookup(registry: registry)
        self.volume = volume
        self.limits = limits
    }

    mutating func reset() {
        entries.removeAll(keepingCapacity: true)
        names.removeAll(keepingCapacity: true)
        linked.removeAll(keepingCapacity: true)
        directoryCount = 0
        allocated = 0
        logical = 0
        fileCount = 0
    }

    @inline(__always)
    mutating func append(name: UnsafeBufferPointer<UInt8>, _ attributes: EntryAttributes) {
        var entry = LiveTree.Entry()
        entry.nameOffset = UInt32(names.count)
        entry.nameLength = UInt16(clamping: name.count)
        entry.modified = UInt32(clamping: attributes.modified)
        entry.fileID = attributes.fileID
        names.append(contentsOf: name)
        names.append(0)  // So that the name can be passed straight to `openat`.

        if attributes.isSystemProtected || volume.isSealed(attributes.fileID) { entry.flags.insert(.systemProtected) }
        if attributes.isCloudOnly { entry.flags.insert(.cloudOnly) }

        let key = attributes.type == .symbolicLink ? nil : ExtensionKey(filename: name)
        switch attributes.type {
        case .directory:
            entry.flags.insert(.directory)
            entry.kind = key.map { kinds.number(for: $0) } ?? BuiltInKind.folder.rawValue
            if attributes.linkCount > 1 { entry.flags.insert(.severalNames) }
            if attributes.isMountPoint { entry.flags.insert(.mountPoint) } else { directoryCount += 1 }
        case .file, .symbolicLink, .other:
            entry.allocated = limits.allocated.limited(attributes.allocated)
            entry.logical = limits.logical.limited(attributes.logical)
            allocated += entry.allocated
            logical += entry.logical
            fileCount += 1
            if attributes.type == .symbolicLink {
                entry.flags.insert(.symbolicLink)
                entry.kind = BuiltInKind.symbolicLink.rawValue
            } else if let key {
                entry.kind = kinds.number(for: key)
            } else {
                let isExecutable = attributes.type == .file && attributes.permissions & 0o111 != 0
                entry.kind = (isExecutable ? BuiltInKind.executable : .plain).rawValue
            }
            if attributes.type == .file, attributes.linkCount > 1 {
                entry.flags.insert(.severalNames)
                linked.append(entries.count)
            }
        }
        entries.append(entry)
    }

    /// Stops counting a file because it was already counted under another name.
    mutating func markDuplicate(at index: Int) {
        allocated -= entries[index].allocated
        logical -= entries[index].logical
        entries[index].allocated = 0
        entries[index].logical = 0
        entries[index].flags.insert(.hardLink)
    }
}

/// Lists an open folder. Returns 0, or the error number that stopped it.
protocol DirectoryReader {
    mutating func read(descriptor: Int32, into listing: inout DirectoryListing) -> Int32
}

/// Portable reader: one call to list the names, then one call per item for its attributes.
///
/// On macOS it's used for network volumes, where the bulk call has been reported to return the same entries
/// endlessly on some servers.
struct PortableDirectoryReader: DirectoryReader {
    mutating func read(descriptor: Int32, into listing: inout DirectoryListing) -> Int32 {
        let copy = dup(descriptor)
        guard copy >= 0 else { return errno }
        guard let stream = fdopendir(copy) else {
            let error = errno
            close(copy)
            return error
        }
        defer { closedir(stream) }

        var folder = stat()
        guard fstat(descriptor, &folder) == 0 else { return errno }

        var failure: Int32 = 0
        while true {
            errno = 0
            guard let item = readdir(stream) else { return errno == 0 ? failure : errno }
            withUnsafePointer(to: &item.pointee.d_name) { tuple in
                let name = UnsafeRawPointer(tuple).assumingMemoryBound(to: CChar.self)
                let length = strlen(name)
                if name[0] == 0x2E, length == 1 || (length == 2 && name[1] == 0x2E) { return }  // "." and ".."

                var info = stat()
                guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    // What was deleted a moment ago isn't missing. But some folders only tell the names of what's in them,
                    // and a server can stop answering at any time. The folder must not look empty then.
                    if errno != ENOENT, failure == 0 { failure = errno }
                    return
                }
                var attributes = EntryAttributes()
                switch info.st_mode & S_IFMT {
                case S_IFREG: attributes.type = .file
                case S_IFDIR: attributes.type = .directory
                case S_IFLNK: attributes.type = .symbolicLink
                default: attributes.type = .other
                }
                attributes.fileID = UInt64(info.st_ino)
                attributes.allocated = Int64(info.st_blocks) &* 512
                attributes.logical = Int64(info.st_size)
                // For a folder, this tells how many folders are in it.
                if attributes.type != .directory { attributes.linkCount = UInt32(clamping: info.st_nlink) }
                attributes.permissions = UInt32(info.st_mode) & 0o7777
                attributes.isMountPoint = attributes.type == .directory && info.st_dev != folder.st_dev
                #if canImport(Darwin)
                attributes.modified = Int64(info.st_mtimespec.tv_sec)
                attributes.isCloudOnly = info.st_flags & UInt32(SF_DATALESS) != 0
                attributes.isSystemProtected = info.st_flags & UInt32(SF_RESTRICTED) != 0
                #else
                attributes.modified = Int64(info.st_mtim.tv_sec)
                #endif
                let bytes = UnsafeRawPointer(name).assumingMemoryBound(to: UInt8.self)
                listing.append(name: UnsafeBufferPointer(start: bytes, count: length), attributes)
            }
        }
    }
}

#if canImport(Darwin)
/// Reads names and attributes of hundreds of items with each system call, using `getattrlistbulk`.
final class BulkDirectoryReader: DirectoryReader {
    private let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 128 * 1024, alignment: 16)
    private var request = attrlist()

    init(volume: ScannedVolume) {
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr =
            attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_ACCESSMASK)
            | attrgroup_t(ATTR_CMN_FLAGS) | attrgroup_t(ATTR_CMN_FILEID)
        request.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        if volume.linksFolders { request.dirattr |= attrgroup_t(ATTR_DIR_LINKCOUNT) }
        request.fileattr =
            attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_TOTALSIZE) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
    }

    deinit { buffer.deallocate() }

    func read(descriptor: Int32, into listing: inout DirectoryListing) -> Int32 {
        while true {
            let count = getattrlistbulk(descriptor, &request, buffer.baseAddress!, buffer.count, 0)
            if count == 0 { return 0 }
            if count < 0 {
                if errno == EINTR { continue }
                return errno
            }
            var record = UnsafeRawPointer(buffer.baseAddress!)
            for _ in 0..<count {
                parse(record, into: &listing)
                record += Int(record.loadUnaligned(as: UInt32.self))
            }
        }
    }

    /// Attributes are packed in the order of their bits, each only if the file system returned it.
    @inline(__always)
    private func parse(_ record: UnsafeRawPointer, into listing: inout DirectoryListing) {
        var cursor = record + MemoryLayout<UInt32>.size

        @inline(__always)
        func next<T: BitwiseCopyable>(_ type: T.Type) -> T {
            defer { cursor += MemoryLayout<T>.size }
            return cursor.loadUnaligned(as: type)
        }

        let returned = next(attribute_set_t.self)
        let common = returned.commonattr
        // An entry that failed on its own, for example because it was deleted a moment ago, is left out.
        if common & attrgroup_t(ATTR_CMN_ERROR) != 0, next(UInt32.self) != 0 { return }
        guard common & attrgroup_t(ATTR_CMN_NAME) != 0 else { return }

        let nameStart = cursor
        let nameInfo = next(attrreference_t.self)
        let name = UnsafeBufferPointer(
            start: (nameStart + Int(nameInfo.attr_dataoffset)).assumingMemoryBound(to: UInt8.self),
            count: max(0, Int(nameInfo.attr_length) - 1))  // Without the terminating zero.

        var attributes = EntryAttributes()
        if common & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
            switch next(fsobj_type_t.self) {
            case 1: attributes.type = .file  // VREG
            case 2: attributes.type = .directory  // VDIR
            case 5: attributes.type = .symbolicLink  // VLNK
            default: attributes.type = .other
            }
        }
        if common & attrgroup_t(ATTR_CMN_MODTIME) != 0 { attributes.modified = Int64(next(timespec.self).tv_sec) }
        if common & attrgroup_t(ATTR_CMN_ACCESSMASK) != 0 { attributes.permissions = next(UInt32.self) }
        if common & attrgroup_t(ATTR_CMN_FLAGS) != 0 {
            let flags = next(UInt32.self)
            attributes.isCloudOnly = flags & UInt32(SF_DATALESS) != 0
            attributes.isSystemProtected = flags & UInt32(SF_RESTRICTED) != 0
        }
        if common & attrgroup_t(ATTR_CMN_FILEID) != 0 { attributes.fileID = next(UInt64.self) }

        if returned.dirattr & attrgroup_t(ATTR_DIR_LINKCOUNT) != 0 { attributes.linkCount = next(UInt32.self) }
        if returned.dirattr & attrgroup_t(ATTR_DIR_MOUNTSTATUS) != 0 {
            // Set for mounted volumes and for automount triggers. Folders joined by firmlinks, which is how
            // /Users and /Applications appear on the system volume, aren't mount points and are followed.
            attributes.isMountPoint = next(UInt32.self) != 0
        }
        if returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 { attributes.linkCount = next(UInt32.self) }
        if returned.fileattr & attrgroup_t(ATTR_FILE_TOTALSIZE) != 0 { attributes.logical = next(off_t.self) }
        if returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 {
            attributes.allocated = next(off_t.self)
        } else {
            attributes.allocated = attributes.logical
        }
        listing.append(name: name, attributes)
    }
}
#endif
