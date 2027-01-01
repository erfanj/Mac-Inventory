import Foundation
import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Finds out how much space deleting something would really free.
///
/// Copies made with Finder and local Time Machine snapshots share their data with the original. As long as one of
/// them is left, that data stays on disk. The same goes for a file that also has a name somewhere else (a hard link).
///
/// Only the disk knows, and it has to be asked about every single file. So the answers are kept: as long as the same
/// scan is shown, no file is asked about twice, whatever is moved to the Trash or scanned again in the meantime.
public final class ReclaimableSpace: Sendable {
    private let answers = Mutex(Answers())
    private let askedCount = Atomic<Int>(0)

    /// Keep one of these for each scan. Other scans have other identifiers.
    public init() {}

    /// How many files the disk has been asked about. Goes up while something is being measured.
    public var askedFiles: Int { askedCount.load(ordering: .relaxed) }

    /// How many files the disk has to be asked about before it's clear how much space some items would free.
    public func unknownFiles(in ids: [NodeID], of tree: FileTree) -> Int {
        guard tree.volume.sharesData else { return 0 }
        let answers = answers.withLock { $0 }
        var count = 0
        for id in ids {
            tree.visitFiles(in: id, opensPackages: true) { index, node in
                if node.allocated > 0, !answers.isKnown(index) { count += 1 }
            }
        }
        return count
    }

    /// Adds up all files inside some items, none of which may be inside another. Returns nil if the disk can't tell, if
    /// that takes too long, or if the task is cancelled. What was found out until then is kept.
    ///
    /// This can be a lot of files, so call it in the background.
    public func measure(_ ids: [NodeID], in tree: FileTree, within limit: Duration? = nil) -> Int64? {
        let end = limit.map { ContinuousClock.now + $0 }
        func isTimeUp() -> Bool { Task.isCancelled || end.map { ContinuousClock.now >= $0 } ?? false }

        let known = answers.withLock { $0 }
        let namesInTrash = tree.namesInTrash(with: ids)
        var total: Int64 = 0
        var isComplete = true
        // Files of the same folder are next to each other in here.
        var unknown: [Int] = []
        for id in ids {
            tree.visitFiles(in: id, opensPackages: true) { index, node in
                guard isComplete, node.allocated > 0 else { return }
                if node.flags.contains(.severalNames) {
                    // As long as a file has another name, nothing becomes free. That can change at any time.
                    isComplete = !isTimeUp()
                    let count = tree.withPath(of: NodeID(index), Self.linkCount)
                    if count > namesInTrash[node.fileID] ?? 0 { return }
                }
                if !tree.volume.sharesData {
                    total += node.allocated
                } else if let size = known.size(of: index, allocated: node.allocated) {
                    total += size
                } else {
                    unknown.append(index)
                }
            }
        }

        var start = 0
        while start < unknown.count, isComplete {
            let folder = tree.nodes[unknown[start]].parent
            let end = unknown[start...].firstIndex { tree.nodes[$0].parent != folder } ?? unknown.count
            // A folder can have a hundred thousand files.
            for chunk in stride(from: start, to: end, by: 1_000) {
                isComplete = isComplete && !isTimeUp()
                guard isComplete else { break }
                let files = unknown[chunk..<min(chunk + 1_000, end)]
                let sizes = files.map { file in
                    tree.withPath(of: NodeID(file)) { Self.privateSize(atPath: $0, allocated: tree.nodes[file].allocated) }
                }
                askedCount.add(files.count, ordering: .relaxed)
                answers.withLock { answers in
                    for case (let file, let size?) in zip(files, sizes) {
                        answers.add(size, for: file, allocated: tree.nodes[file].allocated)
                        total += size
                    }
                }
                isComplete = sizes.allSatisfy { $0 != nil }
            }
            start = end
        }
        return isComplete ? total : nil
    }

    /// How many names a file has now.
    private static func linkCount(atPath path: UnsafePointer<CChar>) -> Int {
        var info = stat()
        return lstat(path, &info) == 0 ? Int(info.st_nlink) : 0
    }

    /// The part of a file's size that it doesn't share with copies or snapshots.
    static func privateSize(atPath path: UnsafePointer<CChar>, allocated: Int64) -> Int64? {
        #if canImport(Darwin)
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // The answer is a 4 byte length followed directly by an 8 byte size.
        var reply = (UInt64(0), UInt64(0))
        let options = UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED)
        return withUnsafeMutableBytes(of: &reply) { reply in
            if getattrlist(path, &request, reply.baseAddress!, reply.count, options) == 0 {
                guard reply.loadUnaligned(as: UInt32.self) >= 12 else { return nil }
                return Int64(reply.loadUnaligned(fromByteOffset: 4, as: off_t.self))
            }
            switch errno {
            case ENOENT, ENOTDIR: return 0  // It's already gone.
            case EINVAL, ENOTSUP: return allocated  // Only APFS lets files share data.
            default: return nil
            }
        }
        #else
        return allocated
        #endif
    }

    #if canImport(Darwin)
    /// The same for all files of a folder at once, by their number. That saves the system from looking up each path.
    /// Returns nil if the disk can't do that.
    static func privateSizes(inFolderAtPath path: UnsafePointer<CChar>) -> [UInt64: Int64]? {
        // If the folder has moved to the cloud since the scan, listing it would bring it back.
        let (kind, scope) = (IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        let policy = getiopolicy_np(kind, scope)
        _ = setiopolicy_np(kind, scope, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { _ = setiopolicy_np(kind, scope, policy) }

        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr =
            attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_FILEID)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 64 * 1024, alignment: 16)
        defer { buffer.deallocate() }

        var sizes: [UInt64: Int64] = [:]
        while true {
            let count = getattrlistbulk(
                descriptor, &request, buffer.baseAddress!, buffer.count, UInt64(FSOPT_ATTR_CMN_EXTENDED))
            if count == 0 { return sizes }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            var record = UnsafeRawPointer(buffer.baseAddress!)
            for _ in 0..<count {
                let length = Int(record.loadUnaligned(as: UInt32.self))
                defer { record += length }
                var cursor = record + MemoryLayout<UInt32>.size
                func next<T: BitwiseCopyable>(_ type: T.Type) -> T {
                    defer { cursor += MemoryLayout<T>.size }
                    return cursor.loadUnaligned(as: type)
                }
                let returned = next(attribute_set_t.self)
                if returned.commonattr & attrgroup_t(ATTR_CMN_ERROR) != 0, next(UInt32.self) != 0 { continue }
                if returned.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 { _ = next(attrreference_t.self) }
                guard
                    returned.commonattr & attrgroup_t(ATTR_CMN_FILEID) != 0,
                    returned.forkattr & attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) != 0
                else { continue }
                let fileID = next(UInt64.self)
                sizes[fileID] = Int64(next(off_t.self))
            }
        }
    }
    #endif
}

/// What the disk has said about the files of a scan. There can be millions, so most of them only take one byte.
private struct Answers {
    private enum Part: UInt8 { case unknown, all, none, some }

    private var parts: ContiguousArray<Part> = []
    private var sizes: [Int: Int64] = [:]

    func isKnown(_ index: Int) -> Bool { index < parts.count && parts[index] != .unknown }

    func size(of index: Int, allocated: Int64) -> Int64? {
        guard index < parts.count else { return nil }
        return switch parts[index] {
        case .unknown: nil
        case .all: allocated
        case .none: 0
        case .some: sizes[index]
        }
    }

    mutating func add(_ size: Int64, for index: Int, allocated: Int64) {
        if index >= parts.count { parts.append(contentsOf: repeatElement(.unknown, count: index + 1 - parts.count)) }
        parts[index] = size == allocated ? .all : size == 0 ? .none : .some
        if parts[index] == .some { sizes[index] = size }
    }
}

extension FileTree {
    /// Passes the path on in the form that the file system wants.
    fileprivate func withPath<T>(of id: NodeID, _ body: (UnsafePointer<CChar>) -> T) -> T {
        (pathBytes(of: id) + [0]).withUnsafeBufferPointer { buffer in
            buffer.withMemoryRebound(to: CChar.self) { body($0.baseAddress!) }
        }
    }
}
