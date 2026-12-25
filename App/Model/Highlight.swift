import InventoryCore

/// The files that stand out in the map while all others are dimmed.
enum Highlight: Hashable {
    case category(FileCategory)
    case kind(FileKind)

    func includes(_ kind: FileKind) -> Bool {
        switch self {
        case .category(let category): kind.category == category
        case .kind(let wanted): kind.id == wanted.id
        }
    }

    var category: FileCategory {
        switch self {
        case .category(let category): category
        case .kind(let kind): kind.category
        }
    }

    var title: String {
        switch self {
        case .category(let category): category.title
        case .kind(let kind): kind.name
        }
    }
}
