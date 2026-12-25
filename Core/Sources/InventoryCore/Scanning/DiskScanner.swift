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
    public let folderCount: Int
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

    private let threadPlan: ThreadPlan
    private let threadCount = Atomic<Int>(0)
    private let wantedThreadCount: Atomic<Int>

    private let live: LiveTree
    private let registry = KindRegistry()
    private let links = HardLinks()
    private let isCancelled = Atomic<Bool>(false)
    private let isFull = Atomic<Bool>(false)
    private let currentDirectory = Atomic<Int>(0)
    /// Held while the finished tree is being changed, which mustn't happen while a preview reads it.
    private let settling = Mutex(())
    private let alwaysReadsPortably: Bool

    /// - Parameter threadCount: Pass nil for as many as it takes to be fast.
    public convenience init(path: String, threadCount: Int? = nil) {
        self.init(path: path, threadPlan: threadCount.map(ThreadPlan.fixed) ?? .automatic())
    }

    /// - Parameter alwaysReadsPortably: This is slower. It's here to check the fast reader against.
    init(path: String, threadPlan: ThreadPlan, alwaysReadsPortably: Bool = false) {
        self.alwaysReadsPortably = alwaysReadsPortably
        self.threadPlan = threadPlan
        wantedThreadCount = Atomic(threadPlan.start)
        rootPath = Self.canonicalPath(path)
        live = LiveTree(rootPath: rootPath)
    }

    // MARK: Watching a scan

    public var progress: ScanProgress {
        let path = live.pathBytes(ofDirectory: currentDirectory.load(ordering: .acquiring))
        var progress = ScanProgress()
        progress.files = Int(live.directories.base[0].files.load(ordering: .relaxed))
        progress.folders = live.directories.count
        progress.allocated = live.directories.base[0].allocated.load(ordering: .relaxed)
        progress.currentPath = String(decoding: path, as: UTF8.self)
        return progress
    }

    /// The largest items found so far, as a tree that can be displayed while the scan goes on.
    public func preview(limit: Int = 20_000) -> FileTree {
        settling.withLock { _ in TreeBuilder(live: live, registry: registry).preview(limit: limit) }
    }

    public func cancel() { isCancelled.store(true, ordering: .relaxed) }

    // MARK: Running a scan

    /// Runs the scan without blocking the caller. Cancelling the task stops it. Call this once.
    public func run() async throws -> ScanResult {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let thread = Thread { continuation.resume(with: Result { try self.runBlocking() }) }
                thread.qualityOfService = .userInitiated
                thread.start()
            }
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

        let queue = WorkQueue(first: WorkItem(directory: 0, parent: nil))
        let threads = DispatchGroup()
        startThreads(in: threads, for: queue)
        var meter = LoadMeter()
        var temp: [(Int, ThreadPlan.Load)] = []
        while threads.wait(timeout: .now() + threadPlan.interval) == .timedOut {
            let load = meter.measure()
            // If some threads have nothing to do, more of them won't help.
            if queue.hasIdleWorkers { continue }
            let count = threadPlan.adjust(wantedThreadCount.load(ordering: .relaxed), load)
            temp.append((count, load))
            wantedThreadCount.store(count, ordering: .relaxed)
            startThreads(in: threads, for: queue)
        }

        if CommandLine.arguments.contains("--temp"), !temp.isEmpty {
            let n = Double(temp.count)
            print(String(
                format: "TEMP threads %.1f (at most %d), busy cores %.1f, %.0f reads/s, first: %@",
                temp.reduce(0) { $0 + Double($1.0) } / n, temp.map(\.0).max()!,
                temp.reduce(0) { $0 + $1.1.busyCores } / n, temp.reduce(0) { $0 + $1.1.readsPerSecond } / n,
                temp.prefix(8).map { String($0.0) }.joined(separator: " ")))
        }
        if isFull.load(ordering: .relaxed) { throw ScanError.tooManyItems }
        if isCancelled.load(ordering: .relaxed) { throw ScanError.cancelled }

        settling.withLock { _ in links.settle(in: live) }
        let (tree, issues) = TreeBuilder(live: live, registry: registry).build()
        return ScanResult(
            tree: tree, issues: issues, folderCount: live.directories.count, duration: clock.now - start)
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
        if !alwaysReadsPortably, Self.isLocalVolume(rootPath) {
            work(on: queue, reader: BulkDirectoryReader())
            return
        }
        #endif
        work(on: queue, reader: PortableDirectoryReader())
    }

    private func work(on queue: WorkQueue, reader: some DirectoryReader) {
        var reader = reader
        var listing = DirectoryListing(registry: registry)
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

        for link in listing.linked {
            let isFirst = links.register(
                fileID: link.fileID, entry: firstEntry + link.entry, allocated: listing.entries[link.entry].allocated,
                logical: listing.entries[link.entry].logical)
            if !isFirst { listing.markDuplicate(at: link.entry) }
        }

        listing.names.withUnsafeBufferPointer { names in
            (live.names.base + firstName).initialize(from: names.baseAddress!, count: names.count)
        }
        let parentHandle = listing.directoryCount > 0 && DirectoryHandle.hasBudget ? handle : nil
        var directory = firstDirectory
        for (offset, var entry) in listing.entries.enumerated() {
            entry.parent = UInt32(folderEntry)
            entry.nameOffset += UInt32(firstName)
            if entry.flags.contains(.directory), !entry.flags.contains(.mountPoint) {
                entry.directory = UInt32(directory)
                (live.directories.base + directory).initialize(
                    to: LiveTree.Directory(entry: UInt32(firstEntry + offset), parent: UInt32(item.directory)))
                // A folder that lives in iCloud can't be listed without downloading it.
                if !entry.flags.contains(.cloudOnly) {
                    pending.append(WorkItem(directory: directory, parent: parentHandle))
                }
                directory += 1
            }
            (live.entries.base + firstEntry + offset).initialize(to: entry)
        }

        let packed = UInt64(firstEntry) << 32 | UInt64(listing.entries.count)
        live.directories.base[item.directory].children.store(packed, ordering: .releasing)
        live.addToTotals(
            of: item.directory, allocated: listing.allocated, logical: listing.logical, files: listing.fileCount)
        return listing.entries.reduce(0) { count, entry in
            entry.flags.contains(.directory) && entry.flags.isDisjoint(with: [.mountPoint, .cloudOnly]) ? count + 1 : count
        }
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

    // MARK: Paths and volumes

    /// Resolves symbolic links, so that the tree's paths are the real ones.
    private static func canonicalPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    #if canImport(Darwin)
    private static func isLocalVolume(_ path: String) -> Bool {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return true }
        return info.f_flags & UInt32(MNT_LOCAL) != 0
    }
    #endif
}
