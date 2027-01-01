import Foundation
import InventoryCore

/// What a folder consists of, broken down by what the colours on the map stand for.
enum Legend: Sendable {
    case kinds([CategoryUsage])
    case ages([AgeUsage])
    /// What has changed since an earlier scan. That's where to look up what's gone.
    case changes(TreeComparison.Summary, since: FileTree, from: Date)

    /// How many files there are in all, and how much space they use. That's nothing for what has changed, because what's
    /// gone isn't there.
    var total: (files: Int, bytes: Int64)? {
        switch self {
        case .kinds(let usage): (usage.reduce(0) { $0 + $1.files }, usage.reduce(0) { $0 + $1.bytes })
        case .ages(let usage): (usage.reduce(0) { $0 + $1.files }, usage.reduce(0) { $0 + $1.bytes })
        case .changes: nil
        }
    }

    var isEmpty: Bool {
        switch self {
        case .kinds(let usage): usage.isEmpty
        case .ages(let usage): usage.isEmpty
        case .changes(let summary, _, _): summary.totals.isEmpty
        }
    }
}

/// Everything that the numbers in the inspector depend on.
struct LegendRequest: Sendable {
    let tree: FileTree
    let folder: NodeID
    let metric: SizeMetric
    let opensPackages: Bool
    let coloring: TreemapColoring
    /// When the scan was made that the tree is compared with.
    let earlierDate: Date?
    let highlight: Highlight?
    let filter: FileFilter
    /// What the filter picks. Nil if it lets everything through.
    let picked: NodeSet?
    /// The moment from which the age of files is seen.
    let now: UInt32

    private static let fileLimit = 200
    /// The inspector lays out all of them at once.
    private static let changeLimit = 60

    /// This takes a moment.
    func legend() -> Legend {
        switch coloring {
        case .kind: .kinds(tree.usage(in: folder, metric: metric, opensPackages: opensPackages, where: isPicked))
        case .age(let now):
            .ages(tree.ages(in: folder, metric: metric, opensPackages: opensPackages, at: now, where: isPicked))
        case .change(let comparison):
            .changes(changes(comparison), since: comparison.earlier, from: earlierDate ?? .distantPast)
        }
    }

    /// Only those that are highlighted, if something is.
    func largestFiles() -> [NodeID] {
        tree.largestFiles(in: folder, limit: Self.fileLimit, metric: metric, opensPackages: opensPackages) { id in
            guard isPicked(id) else { return false }
            return highlight.map { coloring.includes(id, of: tree, metric: metric, in: $0) } ?? true
        }
    }

    private func isPicked(_ id: NodeID) -> Bool { picked?.contains(id) ?? true }

    private func changes(_ comparison: TreeComparison) -> TreeComparison.Summary {
        let wanted: TreeComparison.Change? = if case .change(let change) = highlight { change } else { nil }
        guard let picked else {
            return comparison.summary(
                of: tree, in: folder, metric: metric, opensPackages: opensPackages, limit: Self.changeLimit,
                listing: wanted)
        }
        // What's gone has to fit as well.
        let pickedBefore = comparison.earlier.items(
            pickedBy: filter, metric: metric, opensPackages: opensPackages, at: now)
        return comparison.summary(
            of: tree, in: folder, metric: metric, opensPackages: opensPackages, limit: Self.changeLimit, listing: wanted
        ) { item in
            switch item {
            case .current(let id): picked.contains(id)
            case .earlier(let id): pickedBefore.contains(id)
            }
        }
    }
}
