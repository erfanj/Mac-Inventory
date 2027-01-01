import Foundation

/// Folders that are different from others when it comes to the Trash.
enum SpecialFolders {
    /// A Mac or someone's account doesn't work without these, or everything in a cloud would be gone with them. macOS
    /// protects most of them, but not all, and not on every Mac. Whoever sees a large Library on the map could take it for
    /// something to throw away. What's in these folders can still go.
    static func essential(home: String) -> [Pattern] {
        let inHome = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public"]
        let inLibrary = [
            "Application Scripts", "Application Support", "Caches", "CloudStorage", "CloudStorage/*", "Containers",
            "Group Containers", "Keychains", "Mobile Documents", "Mobile Documents/*", "Preferences",
        ]
        let perHome = [""] + inHome.map { "/\($0)" } + inLibrary.map { "/Library/\($0)" }
        let perMac = ["*", "private/*", "private/var/*", "Library/Extensions", "Library/Frameworks", "Library/LaunchDaemons"]
        return (homes(including: home).flatMap { home in perHome.map { home + $0 } } + perMac
            + inLibrary.map { "Library/\($0)" }).map(Pattern.init)
    }

    /// What's in these was thrown away already.
    static func trash(home: String) -> [Pattern] {
        (homes(including: home).map { $0 + "/.Trash" } + [".Trashes", "Volumes/*/.Trashes"]).map(Pattern.init)
    }

    private static func homes(including home: String) -> [String] { ["Users/*", home] }

    /// Whether a folder is a Trash, or was one before someone copied the folder around it.
    static func isNameOfTrash(_ name: some Collection<UInt8>) -> Bool {
        (name.count == 6 || name.count == 8) && namesOfTrash.contains { name.elementsEqual($0) }
    }

    private static let namesOfTrash = [".Trash", ".Trashes"].map { Array($0.utf8) }
}

/// A path in which each name can have a star. It stands for any characters.
struct Pattern {
    let names: [[UInt8]]

    init(_ path: String) { names = path.split(separator: "/").map { Array($0.utf8) } }

    /// Whether a name fits one with at most one star in it.
    static func fits(_ name: some BidirectionalCollection<UInt8>, _ pattern: [UInt8]) -> Bool {
        guard let star = pattern.firstIndex(of: UInt8(ascii: "*")) else { return name.elementsEqual(pattern) }
        let (start, end) = (pattern[..<star], pattern[(star + 1)...])
        return name.count >= start.count + end.count && name.starts(with: start)
            && name.suffix(end.count).elementsEqual(end)
    }
}

extension FileTree {
    /// Marks the folders that are special.
    mutating func markSpecialFolders(home: String) {
        for index in SpecialFolders.essential(home: home).flatMap(items) { nodes[index].flags.insert(.essential) }
        for index in SpecialFolders.trash(home: home).flatMap(items) { nodes[index].flags.insert(.trash) }
    }

    /// The folders at a path, seen from the top of the startup disk.
    private func items(at path: Pattern) -> [Int] {
        var root = rootPath.utf8.split(separator: UInt8(ascii: "/")).map(Array.init)
        // That's where everything really is that someone can change. It only seems to be at the top.
        let data = ["System", "Volumes", "Data"].map { Array($0.utf8) }
        if root.starts(with: data) { root.removeFirst(data.count) }
        guard root.count <= path.names.count, zip(root, path.names).allSatisfy({ Pattern.fits($0, $1) }) else { return [] }
        return path.names[root.count...].reduce([0]) { folders, name in
            folders.flatMap { nodes[$0].children.filter { nodes[$0].isDirectory && Pattern.fits(nameBytes(of: $0), name) } }
        }
    }

    /// What else can happen when someone throws an item away, because of where it is.
    public enum Consequence: Sendable {
        /// It's gone from other devices as well.
        case vanishesElsewhere
        /// Apps lose what they've kept there.
        case appsLoseData
    }

    public func consequence(ofTrashing id: NodeID) -> Consequence? {
        let names = pathBytes(of: id).split(separator: UInt8(ascii: "/"))
        // The Library is in a home folder, or at the top of the startup disk. Elsewhere, it's just a folder.
        guard let library = names.prefix(3).firstIndex(where: { $0.elementsEqual("Library".utf8) }),
            library == 0 || library == 2 && names[0].elementsEqual("Users".utf8), names.count > library + 1
        else { return nil }
        let inside = names[(library + 1)...]
        func isInside(_ names: String...) -> Bool {
            inside.contains { name in names.contains { Pattern.fits(name, Array($0.utf8)) } }
        }
        if ["Mobile Documents", "CloudStorage"].contains(where: { inside.first!.elementsEqual($0.utf8) }) {
            return .vanishesElsewhere
        }
        // That's made to be thrown away.
        return isInside("Caches", "Logs", "DerivedData", "* DeviceSupport") ? nil : .appsLoseData
    }

    /// Whether an item was thrown away already, or is the Trash itself.
    public func isInTrash(_ id: NodeID) -> Bool {
        var current = id
        while !self[current].flags.contains(.trash) {
            guard let folder = parent(of: current) else { return false }
            current = folder
        }
        return true
    }
}
