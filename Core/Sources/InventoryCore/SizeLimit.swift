import Synchronization

/// Keeps the sizes of a tree's files small enough that no sum of them is too large for an Int64.
///
/// A file can claim to have 8 EB without using any of it, and two of these would already be too much. Some servers also
/// report sizes that make no sense, such as negative ones. Everything that a disk can really hold stays as it is.
final class SizeLimit: Sendable {
    /// All files of a tree together never have more than this.
    static let total: Int64 = 5 << 60
    /// No disk is larger than this. It still fits into an Int64 together with the files, twice.
    static let disk: Int64 = 1 << 60

    /// A scan has room for 2^26 items. So even if all of them had this size, they would only have 2^62 bytes.
    private static let ordinary: Int64 = 1 << 36
    /// What all the larger ones can have together.
    private let rest = Atomic<Int64>(1 << 60)

    func limited(_ size: Int64) -> Int64 {
        if size <= Self.ordinary { return max(0, size) }
        var left = rest.load(ordering: .relaxed)
        while left > Self.ordinary {
            let result = rest.compareExchange(expected: left, desired: left - min(size, left), ordering: .relaxed)
            if result.exchanged { return min(size, left) }
            left = result.original
        }
        return Self.ordinary
    }
}
