import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A large block of address space that many threads append to without locking.
///
/// Memory is only committed as it's written to, so reserving far more than a typical scan needs costs nothing
/// and elements never move. Slots are handed out by a single atomic addition.
final class Arena<Element: ~Copyable>: @unchecked Sendable {
    let base: UnsafeMutablePointer<Element>
    let capacity: Int
    private let used = Atomic<Int>(0)

    init(capacity: Int) {
        let bytes = capacity * MemoryLayout<Element>.stride
        let memory = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0)
        guard let memory, memory != UnsafeMutableRawPointer(bitPattern: -1) else {
            fatalError("Couldn't reserve \(bytes) bytes of address space")
        }
        base = memory.bindMemory(to: Element.self, capacity: capacity)
        self.capacity = capacity
    }

    deinit { munmap(base, capacity * MemoryLayout<Element>.stride) }

    /// Claims `count` consecutive slots and returns the index of the first, or nil if there's no room left.
    func reserve(_ count: Int) -> Int? {
        let start = used.add(count, ordering: .relaxed).oldValue
        return start + count <= capacity ? start : nil
    }

    /// Slots handed out so far.
    var count: Int { min(used.load(ordering: .relaxed), capacity) }
}
