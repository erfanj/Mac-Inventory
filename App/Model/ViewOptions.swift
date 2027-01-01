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

    /// What the colours of the map stand for, unless it shows what has changed since an earlier scan.
    enum Coloring: String, Codable, CaseIterable, Identifiable {
        case kind, modified

        var id: Self { self }

        var title: String {
            switch self {
            case .kind: "Kind"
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
    var coloring = Coloring.kind

    private static let key = "viewOptions"

    static var saved: ViewOptions {
        guard let data = UserDefaults.standard.data(forKey: key) else { return ViewOptions() }
        return (try? JSONDecoder().decode(ViewOptions.self, from: data)) ?? ViewOptions()
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

extension ViewOptions {
    /// What another version of the app has saved can lack an option, or have one that this version doesn't know. All others
    /// should still be as they were.
    init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, into value: inout Value) {
            if let known = try? saved.decode(Value.self, forKey: key) { value = known }
        }
        self.init()
        read(.metric, into: &metric)
        read(.opensPackages, into: &opensPackages)
        read(.showsFreeSpace, into: &showsFreeSpace)
        read(.showsOtherSpace, into: &showsOtherSpace)
        read(.showsTitles, into: &showsTitles)
        read(.order, into: &order)
        read(.coloring, into: &coloring)
    }

    /// Whether tiles are in the same places. The other options don't move any.
    func hasSameLayout(as other: ViewOptions) -> Bool {
        var other = other
        (other.order, other.coloring) = (order, coloring)
        return self == other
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
