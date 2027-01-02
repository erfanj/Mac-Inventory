import Foundation
import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct ScanProgress: Sendable {
    public var files = 0
    public var folders = 0
    public var allocated: Int64 = 0
    /// A folder that was being read a moment ago.
    public var currentPath = ""

    public init() {}
}

/// A folder that couldn't be read.
public struct ScanIssue: Sendable, Hashable {
    public let path: String
    public let errorNumber: Int32

    /// macOS is withholding the folder until the app gets Full Disk Access. Ordinary permission problems
    /// report EACCES instead.
    public var isPrivacyRestriction: Bool { errorNumber == EPERM }
}

public struct ScanResult: Sendable {
    public var tree: FileTree
    public let issues: [ScanIssue]
    public let duration: Duration
}

public enum ScanError: Error, Equatable {
    case cancelled
    case cannotOpen(path: String, errorNumber: Int32)
    case tooManyItems
}

/// Scans a folder or volume using several threads.
///
/// A scan stays on the volume it started on. Other volumes mounted inside it are listed but not entered.
public final class DiskScanner: Sendable {
    public let rootPath: String

    private let volume: ScannedVolume
    private let leftOut: LeftOutFolders
    private let threadPlan: ThreadPlan
    private let threadCount = Atomic<Int>(0)
    private let wantedThreadCount: Atomic<Int>

    private let live: LiveTree
    private let registry = KindRegistry()
    private let links = HardLinks()
    private let linkedFolders: LinkedFolders
    private let limits = (allocated: SizeLimit(), logical: SizeLimit())
    private let isCancelled = Atomic<Bool>(false)
    private let isFull = Atomic<Bool>(false)
    private let currentDirectory = Atomic<Int>(0)
    /// Held while the finished tree is being changed, which mustn't happen while someone who watches the scan reads it.
    private let settling = Mutex(())
    private let alwaysReadsPortably: Bool

    /// Looks up the folder on the disk, which can take a while.
    ///
    /// - Parameters:
    ///   - leavingOut: Folders to list without looking into them, as paths that `canonicalPath` has returned. They aren't
    ///     looked up here, because one of them may be on a server that doesn't answer.
    ///   - threadCount: Pass nil for as many as it takes to be fast.
    public convenience init(path: String, leavingOut: [String] = [], threadCount: Int? = nil) {
        self.init(path: path, leavingOut: leavingOut, threadPlan: threadCount.map(ThreadPlan.fixed) ?? .automatic())
    }

    /// Scans a folder of a tree again, for `FileTree.replaceContents`.
    public convenience init(_ folder: NodeID, of tree: FileTree, leavingOut: [String] = []) {
        self.init(
            path: tree.path(of: folder), leavingOut: leavingOut, threadPlan: .automatic(),
            countedElsewhere: tree.linkedFolders(countedOutside: folder))
    }

    /// - Parameters:
    ///   - countedElsewhere: The numbers of folders that have another name outside, where their contents count.
    ///   - alwaysReadsPortably: This is slower. It's here to check the fast reader against.
    init(
        path: String, leavingOut: [String] = [], threadPlan: ThreadPlan, countedElsewhere: Set<UInt64> = [],
        alwaysReadsPortably: Bool = false
    ) {
        self.alwaysReadsPortably = alwaysReadsPortably
        self.threadPlan = threadPlan
        linkedFolders = LinkedFolders(countedElsewhere: countedElsewhere)
        wantedThreadCount = Atomic(threadPlan.start)
        rootPath = Self.canonicalPath(path)
        leftOut = LeftOutFolders(leavingOut, in: rootPath)
        volume = ScannedVolume(containing: rootPath)
        var info = stat()
        live = LiveTree(rootPath: rootPath, fileID: stat(rootPath, &info) == 0 ? UInt64(info.st_ino) : 0)
    }

    // MARK: Watching a scan

    public var progress: ScanProgress {
        let path = settling.withLock { _ in live.pathBytes(ofDirectory: currentDirectory.load(ordering: .acquiring)) }
        var progress = ScanProgress()
        progress.files = Int(live.directories.base[0].files.load(ordering: .relaxed))
        progress.folders = live.directories.count
        progress.allocated = live.directories.base[0].allocated.load(ordering: .relaxed)
        progress.currentPath = String(decoding: path, as: UTF8.self)
        return progress
    }

    /// The largest items found so far, as a tree that can be displayed while the scan goes on.
    public func preview(limit: Int = 20_000) -> FileTree {
        settling.withLock { _ in TreeBuilder(live: live, registry: registry, volume: volume).preview(limit: limit) }
    }

    public func cancel() { isCancelled.store(true, ordering: .relaxed) }

    // MARK: Running a scan

    /// Runs the scan without blocking the caller. Call this once.
    ///
    /// Cancelling the task ends this right away. A thread can't be stopped while it waits for a disk that doesn't
    /// answer, so threads may go on for a while. They don't do any more than they've already begun.
    public func run() async throws -> ScanResult {
        try await withTaskCancellationHandler {
            let (results, continuation) = AsyncThrowingStream.makeStream(of: ScanResult.self)
            let thread = Thread {
                do {
                    continuation.yield(try self.runBlocking())
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            thread.qualityOfService = .userInitiated
            thread.start()
            for try await result in results { return result }
            throw ScanError.cancelled
        } onCancel: {
            cancel()
        }
    }

    /// Runs the scan on the calling thread and its helpers. Call this once.
    public func runBlocking() throws -> ScanResult {
        let clock = ContinuousClock()
        let start = clock.now
        _ = DirectoryHandle.budget

        let root = open(rootPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { throw ScanError.cannotOpen(path: rootPath, errorNumber: errno) }
        close(root)

        let queue = WorkQueue(first: WorkItem(directory: 0, leftOut: leftOut.start))
        let threads = DispatchGroup()
        startThreads(in: threads, for: queue)
        var meter = LoadMeter()
        while threads.wait(timeout: .now() + threadPlan.interval) == .timedOut {
            let load = meter.measure()
            // If some threads have nothing to do, more of them won't help.
            if queue.hasIdleWorkers { continue }
            let count = threadPlan.adjust(wantedThreadCount.load(ordering: .relaxed), load)
            wantedThreadCount.store(count, ordering: .relaxed)
            startThreads(in: threads, for: queue)
        }

        if isFull.load(ordering: .relaxed) { throw ScanError.tooManyItems }
        if isCancelled.load(ordering: .relaxed) { throw ScanError.cancelled }

        settling.withLock { _ in
            linkedFolders.settle(in: live)
            links.settle(in: live, prefersLast: volume.linksFolders)
        }
        let (tree, issues) = TreeBuilder(live: live, registry: registry, volume: volume).build()
        return ScanResult(tree: tree, issues: issues, duration: clock.now - start)
    }

    // MARK: Threads

    /// Starts threads until there are as many as wanted.
    private func startThreads(in group: DispatchGroup, for queue: WorkQueue) {
        while threadCount.load(ordering: .relaxed) < wantedThreadCount.load(ordering: .relaxed) {
            threadCount.add(1, ordering: .relaxed)
            group.enter()
            let thread = Thread {
                self.work(on: queue)
                group.leave()
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    /// Whether the current thread should stop because there are more than wanted. If so, it doesn't count any more.
    private func isTooMany() -> Bool {
        var count = threadCount.load(ordering: .relaxed)
        while count > wantedThreadCount.load(ordering: .relaxed) {
            let result = threadCount.compareExchange(expected: count, desired: count - 1, ordering: .relaxed)
            if result.exchanged { return true }
            count = result.original
        }
        return false
    }

    private func work(on queue: WorkQueue) {
        #if canImport(Darwin)
        // Listing a folder that only exists in iCloud would download it. Refuse that, for this thread only.
        _ = setiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        if !alwaysReadsPortably, volume.isLocal {
            work(on: queue, reader: BulkDirectoryReader(volume: volume))
            return
        }
        #endif
        work(on: queue, reader: PortableDirectoryReader())
    }

    private func work(on queue: WorkQueue, reader: some DirectoryReader) {
        var reader = reader
        var listing = DirectoryListing(registry: registry, volume: volume, limits: limits)
        var local: [WorkItem] = []
        while true {
            if isTooMany() { return queue.share(local) }
            if local.isEmpty, !queue.take(into: &local) { return }
            guard let item = local.popLast() else { continue }
            if isCancelled.load(ordering: .relaxed) { return queue.finish() }

            let found = list(item, with: &reader, into: &listing, pending: &local)
            queue.completeItem(adding: found)
            if local.count > 1, queue.hasIdleWorkers { queue.shareHalf(of: &local) }
        }
    }

    /// Lists one folder, publishes its contents and queues its subfolders. Returns how many there are.
    private func list(
        _ item: WorkItem, with reader: inout some DirectoryReader, into listing: inout DirectoryListing,
        pending: inout [WorkItem]
    ) -> Int {
        currentDirectory.store(item.directory, ordering: .releasing)
        let folderEntry = Int(live.directories.base[item.directory].entry)

        let descriptor = openDirectory(item, entry: folderEntry)
        guard descriptor >= 0 else {
            live.directories.base[item.directory].failure.store(errno, ordering: .relaxed)
            return 0
        }
        let handle = DirectoryHandle(adopting: descriptor)

        listing.reset()
        let error = reader.read(descriptor: descriptor, into: &listing)
        if error != 0 { live.directories.base[item.directory].failure.store(error, ordering: .relaxed) }
        guard !listing.entries.isEmpty else { return 0 }

        guard
            let firstEntry = live.entries.reserve(listing.entries.count),
            let firstName = live.names.reserve(listing.names.count),
            let firstDirectory = live.directories.reserve(listing.directoryCount)
        else {
            isFull.store(true, ordering: .relaxed)
            cancel()
            return 0
        }

        for index in listing.linked {
            let entry = listing.entries[index]
            let isFirst = links.register(
                fileID: entry.fileID, entry: firstEntry + index, allocated: entry.allocated, logical: entry.logical)
            if !isFirst { listing.markDuplicate(at: index) }
        }

        listing.names.withUnsafeBufferPointer { names in
            (live.names.base + firstName).initialize(from: names.baseAddress!, count: names.count)
        }
        let parentHandle = listing.directoryCount > 0 && DirectoryHandle.hasBudget ? handle : nil
        var directory = firstDirectory
        var pendingCount = 0
        for (offset, var entry) in listing.entries.enumerated() {
            entry.parent = UInt32(folderEntry)
            entry.nameOffset += UInt32(firstName)
            if entry.flags.contains(.directory), !entry.flags.contains(.mountPoint) {
                entry.directory = UInt32(directory)
                (live.directories.base + directory).initialize(
                    to: LiveTree.Directory(entry: UInt32(firstEntry + offset), parent: UInt32(item.directory)))
                let special = item.leftOut.flatMap { folder in
                    let name = live.names.base + Int(entry.nameOffset)
                    return leftOut.find(UnsafeBufferPointer(start: name, count: Int(entry.nameLength)), in: folder)
                }
                // If something in it is left out, that's only so at this name. So it isn't the same as at the others.
                if special != nil { entry.flags.remove(.severalNames) }
                if special?.isLeftOut == true {
                    entry.flags.insert(.leftOut)
                } else if entry.flags.contains(.severalNames),
                    !linkedFolders.register(fileID: entry.fileID, entry: firstEntry + offset) {
                    entry.flags.insert(.hardLink)
                } else if !entry.flags.contains(.cloudOnly) {  // Those can't be listed without downloading them.
                    pending.append(WorkItem(directory: directory, parent: parentHandle, leftOut: special?.position))
                    pendingCount += 1
                }
                directory += 1
            }
            (live.entries.base + firstEntry + offset).initialize(to: entry)
        }

        let packed = UInt64(firstEntry) << 32 | UInt64(listing.entries.count)
        live.directories.base[item.directory].children.store(packed, ordering: .releasing)
        live.addToTotals(
            of: item.directory, allocated: listing.allocated, logical: listing.logical, files: listing.fileCount)
        return pendingCount
    }

    private func openDirectory(_ item: WorkItem, entry: Int) -> Int32 {
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC
        if let parent = item.parent {
            let name = UnsafeRawPointer(live.names.base + Int(live.entries.base[entry].nameOffset))
            return openat(parent.descriptor, name.assumingMemoryBound(to: CChar.self), flags | O_NOFOLLOW)
        }
        let path = live.pathBytes(ofDirectory: item.directory) + [0]
        return path.withUnsafeBufferPointer { buffer in
            buffer.withMemoryRebound(to: CChar.self) { open($0.baseAddress!, flags) }
        }
    }

    /// The path without symbolic links. If nothing is there, that's the path itself.
    public static func canonicalPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
