import Foundation
import InventoryCore
import Observation

/// How much space deleting some items would really free, for a view that shows it.
@MainActor @Observable
final class Measurement {
    enum Result: Equatable {
        /// Nobody has asked yet, or the disk can't tell.
        case unknown
        /// So many files are involved that someone has to decide whether it's worth asking the disk about each.
        case tooManyFiles(Int)
        /// How far it is, from 0 to 1.
        case measuring(Double)
        case freed(FreedSpace)
    }

    /// What to measure. When this changes, it's time to measure again.
    struct Subject: Equatable {
        let items: [NodeID]
        /// Of the tree.
        let revision: Int
        let isWanted: Bool
    }

    private(set) var result = Result.unknown
    @ObservationIgnored private var items: [NodeID] = []
    @ObservationIgnored private weak var space: ReclaimableSpace?

    /// As many files as the disk can be asked about in a second or so. More than that takes a decision.
    private static let automaticLimit: Int = {
        // The UI tests use another limit, because their folder doesn't have that many files.
        let limit = UserDefaults.standard.integer(forKey: "measuringLimit")
        return limit > 0 ? limit : 50_000
    }()

    /// Measures some items, none of which is inside another. This is fast if most of them were measured before.
    ///
    /// - Parameter isWanted: Whether someone wants to know, however long it takes.
    func measure(_ items: [NodeID], in tree: FileTree, with space: ReclaimableSpace, isWanted: Bool) async {
        // Until it's done, the last answer stays there. It's still about the same items.
        if items != self.items || space !== self.space { result = .unknown }
        (self.items, self.space) = (items, space)

        let count = await inBackground { space.unknownFiles(in: items, of: tree) }
        guard !Task.isCancelled else { return }
        if count > Self.automaticLimit, !isWanted {
            result = .tooManyFiles(count)
            return
        }
        // Ends together with the measurement.
        async let _ = follow(space, count: count)
        let freed = await inBackground { space.measure(items, in: tree) }
        guard !Task.isCancelled else { return }
        result = freed.map(Result.freed) ?? .unknown
    }

    private func follow(_ space: ReclaimableSpace, count: Int) async {
        // Most of the time, it's over before anyone could read this.
        guard count > 1000 else { return }
        let start = space.askedFiles
        while !Task.isCancelled {
            result = .measuring(min(Double(space.askedFiles - start) / Double(count), 1))
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}
