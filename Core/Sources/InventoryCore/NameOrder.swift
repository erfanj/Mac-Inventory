import Dispatch
import Foundation
import Synchronization

/// The order of names in folders, as in Finder.
///
/// It takes a lot longer to compare two names than to compare two numbers: almost half a second for all 50,000 files in a
/// folder. A list asks for that after every change, so this remembers it.
public struct NameOrder {
    private var known: [NodeID: [NodeID]] = [:]

    public init() {}

    /// - Parameters:
    ///   - items: Some or all of the items in a folder.
    ///   - tree: The same tree every time, or a later version of it. In these, an item never gets another name.
    public mutating func sorted(_ items: [NodeID], in folder: NodeID, of tree: FileTree) -> [NodeID] {
        if let known = known[folder] {
            // Some can be gone by now, or not be wanted this time.
            let left = known.filter(Set(items).contains)
            if left.count == items.count { return left }
        }
        let sorted = items.map { (id: $0, name: tree.name(of: $0)) }
            .sortedInParallel { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map(\.id)
        known[folder] = sorted
        return sorted
    }
}

extension Array where Element: Sendable {
    /// Sorts parts of an array on several processor cores, and then merges them. That's worth it if it takes long to compare
    /// two elements. Those that are equal stay in the same order.
    func sortedInParallel(by isBefore: @Sendable (Element, Element) -> Bool) -> [Element] {
        let parts = Swift.min(ProcessInfo.processInfo.activeProcessorCount, count / 500)
        if parts < 2 { return sorted(by: isBefore) }
        var runs = Self.inParallel(parts) { part in
            self[count * part / parts..<count * (part + 1) / parts].sorted(by: isBefore)
        }
        while runs.count > 1 {
            runs = Self.inParallel((runs.count + 1) / 2) { [runs] pair in
                let second = 2 * pair + 1
                return second < runs.count ? Self.merge(runs[second - 1], runs[second], by: isBefore) : runs[second - 1]
            }
        }
        return runs[0]
    }

    private static func inParallel(_ count: Int, _ work: @Sendable (Int) -> [Element]) -> [[Element]] {
        let results = Mutex([[Element]](repeating: [], count: count))
        DispatchQueue.concurrentPerform(iterations: count) { index in
            let result = work(index)
            results.withLock { $0[index] = result }
        }
        return results.withLock { $0 }
    }

    private static func merge(
        _ first: [Element], _ second: [Element], by isBefore: (Element, Element) -> Bool
    ) -> [Element] {
        var result: [Element] = []
        result.reserveCapacity(first.count + second.count)
        var (i, j) = (0, 0)
        while i < first.count, j < second.count {
            if isBefore(second[j], first[i]) {
                result.append(second[j])
                j += 1
            } else {
                result.append(first[i])
                i += 1
            }
        }
        return result + first[i...] + second[j...]
    }
}
