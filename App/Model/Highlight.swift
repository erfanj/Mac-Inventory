import Foundation
import InventoryCore

/// The files that stand out in the map while all others are dimmed.
enum Highlight: Hashable {
    case category(FileCategory)
    case kind(FileKind)
    case age(FileAge)
    case change(TreeComparison.Change)

    var title: String {
        switch self {
        case .category(let category): category.title
        case .kind(let kind): kind.name
        case .age(let age): age.title
        case .change(let change): change.title
        }
    }

    func color(dark: Bool) -> SRGBColor {
        switch self {
        case .category(let category): category.color(dark: dark)
        case .kind(let kind): kind.category.color(dark: dark)
        case .age(let age): age.color(dark: dark)
        case .change(let change): change.color(dark: dark)
        }
    }

    /// - Parameter group: What `TreemapColors` says about the cell.
    func includes(_ cell: TreemapCell, in group: UInt8) -> Bool {
        switch self {
        case .category(let category): group == category.rawValue
        case .kind(let kind): cell.tint == kind.id
        case .age(let age): group == age.rawValue
        // Nothing of that is on the map. If all of it was dimmed, it would only be harder to read.
        case .change(.gone): true
        case .change(let change): group == change.rawValue
        }
    }
}

extension FileTree {
    /// When a file or the newest file in a folder was last changed. Nil if nobody knows.
    func modificationDate(of id: NodeID) -> Date? {
        self[id].modified > 0 ? Date(timeIntervalSince1970: TimeInterval(self[id].modified)) : nil
    }
}

extension TreemapColoring {
    /// Whether the colours stand for something that can be highlighted like this.
    func fits(_ highlight: Highlight) -> Bool {
        switch (self, highlight) {
        case (.kind, .category), (.kind, .kind), (.age, .age), (.change, .change): true
        default: false
        }
    }

    /// Whether a file belongs to what's highlighted.
    func includes(_ id: NodeID, of tree: FileTree, metric: SizeMetric, in highlight: Highlight) -> Bool {
        switch (self, highlight) {
        case (.kind, .category(let category)): tree.kind(of: id).category == category
        case (.kind, .kind(let kind)): tree[id].kind == kind.id
        case (.age(let now), .age(let age)): FileAge(modified: tree[id].modified, at: now) == age
        case (.change(let comparison), .change(let change)): comparison.change(of: id, in: tree, metric) == change
        default: true
        }
    }

    /// How much an item has changed since an earlier scan. Nil if nobody knows, or if the colours are about something else.
    func difference(of id: NodeID, in tree: FileTree, metric: SizeMetric) -> Int64? {
        guard case .change(let comparison) = self else { return nil }
        return comparison.earlierSize(of: id, metric).map { tree[id].size(metric) - $0 }
    }

    /// What's written next to the name of an item: its size or, if that has changed since an earlier scan, how much.
    func amount(of id: NodeID, in tree: FileTree, metric: SizeMetric) -> String {
        let difference = difference(of: id, in: tree, metric: metric) ?? 0
        return difference == 0 ? tree[id].size(metric).asFileSize : difference.asSignedFileSize
    }

    /// What the colour of an item says in more detail. Nil for the kind, because an icon shows that.
    func remark(on id: NodeID, in tree: FileTree, metric: SizeMetric) -> String? {
        switch self {
        case .kind: return nil
        case .age: return tree.modificationDate(of: id)?.formatted(date: .abbreviated, time: .omitted)
        case .change(let comparison):
            switch comparison.change(of: id, in: tree, metric) {
            case .larger, .smaller: return difference(of: id, in: tree, metric: metric)?.asSignedFileSize
            case let change: return change.title
            }
        }
    }
}
