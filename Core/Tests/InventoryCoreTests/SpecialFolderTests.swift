import Testing

@testable import InventoryCore

/// Nobody should throw away a folder that their Mac needs, just because it looks large on the map.
@Suite struct SpecialFolderTests {
    private static let essential = [
        "Applications", "Library", "Library/Application Support", "Library/LaunchDaemons", "private", "private/var",
        "private/var/folders", "Users", "Users/Shared", "Users/anna", "Users/anna/Library", "Users/me", "Users/me/Desktop",
        "Users/me/Downloads", "Users/me/Library", "Users/me/Library/Application Support", "Users/me/Library/Caches",
        "Users/me/Library/CloudStorage/Dropbox", "Users/me/Library/Mobile Documents/com~apple~CloudDocs",
    ]
    private static let inTrash = [
        ".Trashes", ".Trashes/501", "Users/me/.Trash", "Users/me/.Trash/Old", "Users/me/.Trash/Old/Film.mov",
    ]
    private static let others = [
        "Applications/Chess.app", "Library/Application Support/Player", "Library/Developer", "private/var/folders/zz",
        "Users/anna/Library/Mail", "Users/me/Code", "Users/me/Code/.Trash", "Users/me/Code/Library",
        "Users/me/Code/Library/Caches", "Users/me/Code/Users", "Users/me/Desktop/Film.mov", "Users/me/Library/Caches/Player",
        "Users/me/Library/CloudStorage/Dropbox/Films", "Users/me/Library/Mail",
        "Users/me/Library/Mobile Documents/com~apple~CloudDocs/Film.mov", "opt/homebrew",
    ]

    /// Each path leads to a folder with a file in it.
    private func tree(_ root: String, _ paths: [String], home: String = "/Users/me") -> FileTree {
        func items(_ paths: [[Substring]]) -> [Item] {
            let groups = Dictionary(grouping: paths.filter { !$0.isEmpty }) { $0[0] }
            return [.file("a file", 1)]
                + groups.sorted { $0.key < $1.key }.map { name, paths in
                    .folder(String(name), items(paths.map { Array($0.dropFirst()) }))
                }
        }
        var tree = FileTree(root: root, items(paths.map { $0.split(separator: "/") }))
        tree.markSpecialFolders(home: home)
        return tree
    }

    @Test(arguments: ["/", "/Users", "/Users/me", "/Users/me/Library", "/private", "/System/Volumes/Data"])
    func foldersThatStay(root: String) throws {
        let start = root == "/" || root.hasPrefix("/System") ? "" : root.dropFirst() + "/"
        func inside(_ paths: [String]) -> [String] {
            paths.filter { $0.hasPrefix(start) }.map { String($0.dropFirst(start.count)) }
        }
        let tree = tree(root, inside(Self.essential + Self.inTrash + Self.others))
        for path in inside(Self.essential) {
            let id = try tree.id(path)
            #expect(tree[id].flags.contains(.essential) && !tree.canMoveToTrash(id) && !tree.isInTrash(id), "\(path)")
            #expect(tree.canMoveToTrash(try tree.id(path + "/a file")), "What's in \(path) can go")
        }
        for path in inside(Self.inTrash) {
            let id = try tree.id(path)
            #expect(tree.isInTrash(id) && !tree.canMoveToTrash(id), "\(path)")
            #expect(!tree.canMoveToTrash(try tree.id(path + "/a file")), "\(path)")
        }
        for path in inside(Self.others) {
            let id = try tree.id(path)
            #expect(tree.canMoveToTrash(id) && !tree.isInTrash(id), "\(path)")
        }
    }

    @Test func otherDisks() throws {
        let paths = [".Trashes/501", "Library/Caches", "Users/me/Library", "home/Library/Caches", "home/.Trash", "Films"]
        let disk = tree("/Volumes/Big", paths)
        let free = disk.allIDs.filter { disk.canMoveToTrash($0) }.map { disk.path(of: $0) }.filter { !$0.hasSuffix("a file") }
        #expect(Set(free) == Set([
            "Library", "Library/Caches", "Users", "Users/me", "Users/me/Library", "home", "home/Library", "home/Library/Caches",
            "home/.Trash", "Films",
        ].map { "/Volumes/Big/" + $0 }), "A copy of a startup disk is just a folder")

        // Some people have their home folder on another disk.
        let home = tree("/Volumes/Big", paths, home: "/Volumes/Big/home")
        for path in ["home", "home/Library", "home/Library/Caches", "home/.Trash"] {
            #expect(!home.canMoveToTrash(try home.id(path)), "\(path)")
        }
        #expect(home.canMoveToTrash(try home.id("Films")))
    }

    /// The marks are about where a folder is, so they have to survive another scan of it.
    @Test func scanningAgain() throws {
        var tree = tree("/", ["Users/me/Library/Caches", "Users/me/.Trash/Old"])
        let library = try tree.id("Users/me/Library")
        tree.replaceContents(of: library, with: self.tree("/Users/me/Library", ["Caches/Player"]))
        for path in ["Users/me/Library", "Users/me/Library/Caches"] { #expect(!tree.canMoveToTrash(try tree.id(path))) }
        #expect(tree.canMoveToTrash(try tree.id("Users/me/Library/Caches/Player")))
        let trash = try tree.id("Users/me/.Trash")
        tree.replaceContents(of: trash, with: self.tree("/Users/me/.Trash", ["New"]))
        #expect(!tree.canMoveToTrash(try tree.id("Users/me/.Trash/New")))
    }

    @Test func consequences() throws {
        let expected: [(path: String, consequence: FileTree.Consequence?)] = [
            ("Users/me/Library/Mobile Documents/com~apple~CloudDocs/Film.mov", .vanishesElsewhere),
            ("Users/me/Library/CloudStorage/Dropbox/Films", .vanishesElsewhere),
            ("Users/me/Library/Mail", .appsLoseData), ("Library/Application Support/Player", .appsLoseData),
            ("Users/me/Library/Containers/com.example.mail/Data/Documents", .appsLoseData),
            ("Users/me/Library/Containers/com.example.mail/Data/Library/Caches/Images", nil),
            ("Users/me/Library/Caches/Player", nil), ("Users/me/Library/Logs/Player", nil),
            ("Users/me/Library/Developer/Xcode/DerivedData/Chess", nil),
            ("Users/me/Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 26.1", nil),
            ("Users/me/Library/Developer/CoreSimulator/Devices/0A1B/data", .appsLoseData),
            ("Users/me/Library/Developer/Xcode/Archives", .appsLoseData),
            ("Users/me/Movies/Library/Mail", nil), ("Users/me/Movies", nil), ("Users/me/Library", nil),
            ("Volumes/Big/Library/Mail", nil), ("Applications/Chess.app", nil),
        ]
        for root in ["/", "/Users/me", "/System/Volumes/Data"] {
            let start = root == "/Users/me" ? "Users/me/" : ""
            let examples = expected.filter { $0.path.hasPrefix(start) }
            let tree = tree(root, examples.map { String($0.path.dropFirst(start.count)) })
            for (path, consequence) in examples {
                let id = try tree.id(String(path.dropFirst(start.count)))
                #expect(tree.consequence(ofTrashing: id, home: "/Users/someone") == consequence, "\(path)")
            }
        }

        // Some people have their home folder on another disk.
        let disk = tree("/Volumes/Big", ["home/Library/CloudStorage/Dropbox/Films", "home/Library/Mail", "Library/Mail"])
        for (path, home, consequence) in [
            ("home/Library/CloudStorage/Dropbox/Films", "/Volumes/Big/home", FileTree.Consequence.vanishesElsewhere),
            ("home/Library/Mail", "/Volumes/Big/home", .appsLoseData), ("Library/Mail", "/Volumes/Big/home", nil),
            ("home/Library/CloudStorage/Dropbox/Films", "/Users/me", nil), ("home/Library/Mail", "/Users/me", nil),
        ] as [(String, String, FileTree.Consequence?)] {
            #expect(disk.consequence(ofTrashing: try disk.id(path), home: home) == consequence, "\(path), \(home)")
        }
    }

    @Test func patterns() {
        for (name, pattern, fits) in [
            ("abc", "abc", true), ("abc", "ab", false), ("abc", "*", true), ("", "*", true), ("abc", "a*c", true),
            ("ac", "a*c", true), ("a", "a*a", false), ("iOS DeviceSupport", "* DeviceSupport", true), ("abc", "b*", false),
        ] {
            #expect(Pattern.fits(Array(name.utf8), Array(pattern.utf8)) == fits, "\(name) \(pattern)")
        }
    }
}
