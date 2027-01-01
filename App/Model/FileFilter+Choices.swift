import InventoryCore

/// The filters that people can choose from.
extension FileFilter {
    static let sizes: [Int64] = [10, 100, 1_000, 10_000].map { $0 * 1_000_000 }
    static let ages: [Age] = [
        .within(days: 7), .within(days: 30), .before(days: 182), .before(days: 365), .before(days: 2 * 365),
        .before(days: 5 * 365 + 1),
    ]

    static func title(ofSize bytes: Int64) -> String { "Larger than \(bytes.asFileSize)" }

    /// For example "Larger than 100 MB, not changed in a year".
    var title: String {
        switch (minimumSize, age) {
        case (let size?, let age?): "\(Self.title(ofSize: size)), \(age.title.lowercased())"
        case (let size?, nil): Self.title(ofSize: size)
        case (nil, let age?): age.title.prefix(1) + age.title.dropFirst().lowercased()
        case (nil, nil): "All files"
        }
    }
}

extension FileFilter.Age {
    /// For a menu.
    var title: String {
        switch self {
        case .within(let days): "Changed in the Last \(days) Days"
        case .before(let days) where days < 365: "Not Changed in \(Int((Double(days) / 30.4).rounded())) Months"
        case .before(let days) where days < 2 * 365: "Not Changed in a Year"
        case .before(let days): "Not Changed in \(days / 365) Years"
        }
    }
}
