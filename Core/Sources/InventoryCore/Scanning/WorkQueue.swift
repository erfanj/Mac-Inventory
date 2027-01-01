import Foundation
import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Keeps a folder open for as long as subfolders still have to be opened relative to it, which is cheaper for
/// the system than looking up each full path from the top.
final class DirectoryHandle: Sendable {
    let descriptor: Int32

    private static let openCount = Atomic<Int>(0)

    /// Raises the limit on open files if needed and returns how many folders may be kept open at once.
    static let budget: Int = {
        var limit = rlimit()
        #if canImport(Darwin)
        let resource = RLIMIT_NOFILE
        #else
        let resource = __rlimit_resource_t(RLIMIT_NOFILE.rawValue)
        #endif
        guard getrlimit(resource, &limit) == 0 else { return 64 }
        let wanted = min(rlim_t(8192), limit.rlim_max)
        if limit.rlim_cur < wanted {
            limit.rlim_cur = wanted
            _ = setrlimit(resource, &limit)
            _ = getrlimit(resource, &limit)
        }
        return max(32, Int(min(limit.rlim_cur, 8192)) / 2)
    }()

    static var hasBudget: Bool { openCount.load(ordering: .relaxed) < budget }

    init(adopting descriptor: Int32) {
        self.descriptor = descriptor
        Self.openCount.add(1, ordering: .relaxed)
    }

    deinit {
        close(descriptor)
        Self.openCount.subtract(1, ordering: .relaxed)
    }
}

/// A folder that still has to be listed.
struct WorkItem {
    /// Index in `LiveTree.directories`.
    var directory: Int
    /// The containing folder, if it's being kept open.
    var parent: DirectoryHandle?
    /// Its position in `LeftOutFolders`, if something in it is left out.
    var leftOut: Int?
}

/// Balances work between threads.
///
/// Each thread works through its own list, newest first, and only touches this shared queue when some thread
/// has run dry. That keeps locking rare without any thread sitting idle for long.
final class WorkQueue: @unchecked Sendable {
    private let condition = NSCondition()
    private var shared: [WorkItem] = []
    private var finished = false
    private let idle = Atomic<Int>(0)
    /// Folders that were found but haven't been listed yet. The scan is over when this reaches zero.
    private let outstanding = Atomic<Int>(1)

    init(first: WorkItem) { shared = [first] }

    var hasIdleWorkers: Bool { idle.load(ordering: .relaxed) > 0 }

    /// Hands the oldest half of a thread's list to the others. Those sit highest in the tree, so they tend to
    /// hold the most work.
    func shareHalf(of local: inout [WorkItem]) {
        let count = local.count / 2
        share(local[..<count])
        local.removeFirst(count)
    }

    func share(_ items: some Collection<WorkItem>) {
        guard !items.isEmpty else { return }
        condition.lock()
        shared.append(contentsOf: items)
        condition.broadcast()
        condition.unlock()
    }

    /// Waits for work. Returns false when there will be no more.
    func take(into local: inout [WorkItem]) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        idle.add(1, ordering: .relaxed)
        while shared.isEmpty && !finished { condition.wait() }
        idle.subtract(1, ordering: .relaxed)
        guard !finished else { return false }
        // Leaves something for others.
        let count = max(1, shared.count / 8)
        local.append(contentsOf: shared.suffix(count))
        shared.removeLast(count)
        return true
    }

    /// Reports that one folder is done and how many new ones it contained.
    func completeItem(adding found: Int) {
        if outstanding.add(found - 1, ordering: .acquiringAndReleasing).newValue == 0 { finish() }
    }

    func finish() {
        condition.lock()
        finished = true
        shared.removeAll()
        condition.broadcast()
        condition.unlock()
    }
}
