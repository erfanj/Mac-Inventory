import Foundation
import InventoryCore

/// How a window presents its scan. New windows start with the options that were used last.
struct ViewOptions: Codable, Equatable {
    enum Order: String, Codable, CaseIterable, Identifiable {
        case size, name, modified

        var id: Self { self }

        var title: String {
            switch self {
            case .size: "Size"
            case .name: "Name"
            case .modified: "Date Modified"
            }
        }
    }

    var metric = SizeMetric.allocated
    var opensPackages = false
    var showsFreeSpace = false
    var showsOtherSpace = false
    var showsTitles = true
    var order = Order.size

    private static let key = "viewOptions"

    static var saved: ViewOptions {
        guard let data = UserDefaults.standard.data(forKey: key) else { return ViewOptions() }
        return (try? JSONDecoder().decode(ViewOptions.self, from: data)) ?? ViewOptions()
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

extension SizeMetric {
    var title: String {
        switch self {
        case .allocated: "Size on Disk"
        case .logical: "Size of Contents"
        }
    }
}
