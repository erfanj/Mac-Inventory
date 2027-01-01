import Foundation
import Testing

@testable import InventoryCore

/// Tests what the app suggests to clean up, and above all what it must never suggest.
struct SuggestionTests {
    private let now: UInt32 = 1_800_000_000
    private var recent: UInt32 { now - 5 * 86_400 }
    private var old: UInt32 { now - 200 * 86_400 }

    /// A file in folders, for example "Library/Caches/Player/data".
    private func file(_ path: String, _ size: Int64 = 5_000_000, modified: UInt32? = nil) -> Item {
        let parts = path.split(separator: "/").map(String.init)
        return parts.dropLast().reversed().reduce(.file(parts.last!, size, modified: modified ?? old)) {
            .folder($1, [$0])
        }
    }

    /// Puts folders with the same name together.
    private func merged(_ items: [Item]) -> [Item] {
        var (result, folders): ([Item], [String: [Item]]) = ([], [:])
        for item in items {
            if case .folder(let name, let contents) = item { folders[name, default: []] += contents } else { result.append(item) }
        }
        return result + folders.sorted { $0.key < $1.key }.map { .folder($0.key, merged($0.value)) }
    }

    private func tree(_ root: String, _ items: [Item]) -> FileTree { FileTree(root: root, merged(items)) }

    private func suggestions(in tree: FileTree, home: String = "/Users/me") -> [Suggestion] {
        let result = tree.suggestions(home: home, metric: .allocated, at: now)
        check(result, in: tree)
        return result
    }

    /// What has to be true for any suggestion.
    private func check(_ suggestions: [Suggestion], in tree: FileTree) {
        let all = suggestions.flatMap(\.items)
        #expect(ItemGroup(all.map(\.id), in: tree).items.count == all.count, "None should be inside another")
        #expect(Set(suggestions.map(\.kind)).count == suggestions.count)
        for suggestion in suggestions {
            #expect(!suggestion.items.isEmpty)
            #expect(suggestion.items.allSatisfy { $0.bytes == tree[$0.id].allocated && $0.id != .root })
            #expect(suggestion.items.map(\.bytes) == suggestion.items.map(\.bytes).sorted(by: >))
        }
    }

    private func paths(_ kind: Suggestion.Kind, in tree: FileTree) -> [String] {
        suggestions(in: tree).filter { $0.kind == kind }.flatMap(\.items).map { tree.path(of: $0.id) }.sorted()
    }

    private static let examples: [(path: String, item: String, kind: Suggestion.Kind, title: String)] = [
        ("Library/Developer/Xcode/DerivedData/Chess-abcdefghijklmnopqrstuvwxyzab/a", "DerivedData/Chess-abcdefghijklmnopqrstuvwxyzab",
            .xcodeBuilds, "Chess"),
        ("Library/Developer/CoreSimulator/Caches/dyld/a", "CoreSimulator/Caches/dyld", .xcodeBuilds, "dyld"),
        ("Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 26.1/a", "iOS DeviceSupport/iPhone17,1 26.1", .deviceSupport,
            "iPhone17,1 26.1"),
        ("Library/Developer/CoreSimulator/Devices/0A1B/data/a", "Devices/0A1B/data", .simulators, "0A1B"),
        ("Library/Caches/Homebrew/downloads/a", "Caches/Homebrew", .downloads, "Homebrew"),
        ("Library/Caches/pypoetry/cache/a", "pypoetry/cache", .downloads, "pypoetry"),
        (".npm/_cacache/content/a", ".npm/_cacache", .downloads, ".npm"),
        (".cargo/registry/cache/a", ".cargo/registry", .downloads, ".cargo"),
        (".cache/huggingface/hub/models--a--b/a", "hub/models--a--b", .downloads, "models--a--b"),
        ("Library/Caches/com.example.player/a", "Caches/com.example.player", .appCaches, "com.example.player"),
        ("Library/Caches/Google/Chrome/a", "Google/Chrome", .appCaches, "Chrome"),
        ("Library/Containers/com.example.mail/Data/Library/Caches/images/a", "Library/Caches/images", .appCaches,
            "com.example.mail"),
        ("Library/Group Containers/group.example/Library/Caches/images/a", "Library/Caches/images", .appCaches,
            "group.example"),
        ("Library/Application Support/MobileSync/Backup/00008140-01/a", "Backup/00008140-01", .deviceBackups, "00008140-01"),
        ("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", "data/Docker.raw", .docker, "Docker.raw"),
        (".Trash/Old Film.mov", "/.Trash", .trash, ".Trash"),
    ]

    @Test(arguments: examples.indices) func wellKnownPlaces(number: Int) throws {
        let example = Self.examples[number]
        for root in ["/", "/Users", "/Users/me"] {
            let item = file("/Users/me/\(example.path)")
            var items = [item]
            for _ in root.split(separator: "/") {
                guard case .folder(_, let contents) = items[0] else { return }
                items = contents
            }
            let tree = tree(root, items)
            let found = suggestions(in: tree)
            #expect(found.map(\.kind) == [example.kind], "in \(root)")
            let first = try #require(found.first?.items.first)
            #expect(tree.path(of: first.id).hasSuffix(example.item))
            #expect(tree.title(of: first) == example.title)
        }
    }

    /// Someone can scan a folder further inside as well.
    @Test func partsOfAHomeFolder() {
        let caches = tree("/Users/me/Library/Caches", [file("Homebrew/a"), file("Player/a"), file("JetBrains/a")])
        #expect(paths(.appCaches, in: caches) == ["/Users/me/Library/Caches/Player"])
        #expect(paths(.downloads, in: caches) == ["/Users/me/Library/Caches/Homebrew"])
        // The scanned folder can't go to the Trash, and what's in it isn't known to be a whole cache.
        #expect(suggestions(in: tree("/Users/me/Library/Caches/Player", [file("images/a")])).isEmpty)
        #expect(suggestions(in: tree("/Users/me/Music", [file("Library/Caches/Player/a")])).isEmpty)
    }

    @Test func homeFoldersElsewhere() {
        let tree = tree("/Volumes/Work", [file("me/Library/Caches/Player/a"), file("you/Library/Caches/Player/a")])
        let found = suggestions(in: tree, home: "/Volumes/Work/me").flatMap(\.items).map { tree.path(of: $0.id) }
        #expect(found == ["/Volumes/Work/me/Library/Caches/Player"])
    }

    /// Some programs keep more than copies in their caches.
    @Test(arguments: [
        "Library/Caches/JetBrains/IntelliJIdea2026.3/LocalHistory/changes",
        "Library/Caches/Google/AndroidStudio2026.1/LocalHistory/changes",
        "Library/Caches/pypoetry/virtualenvs/shop/bin/python",
        "Library/Caches/Coursier/arc/jdk/java",
        "Library/Caches/ms-playwright/chromium-1/chrome",
        "Library/Caches/Cypress/14.0/Cypress",
        ".cache/huggingface/token", ".cache/uv/archive/a", ".cargo/bin/rustup", ".npm/_logs/a",
        "Library/Developer/Xcode/Archives/2026-01-01/App.xcarchive/dSYMs/a",
        "Library/Developer/CoreSimulator/Devices/device_set.plist",
        "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw.backup",
        "Library/Application Support/Player/Library/Caches/a",
        "Documents/Library/Caches/Player/a", "Documents/DerivedData/Chess/a",
    ]) func whatCantComeBackIsLeftAlone(path: String) {
        #expect(suggestions(in: tree("/Users/me", [file(path)])).isEmpty)
    }

    @Test func simulatorsAndBackupsHaveToBeOld() {
        let day: UInt32 = 86_400
        func tree(_ age: UInt32) -> FileTree {
            self.tree("/Users/me", [
                file("Library/Developer/CoreSimulator/Devices/A/data/a", modified: old),
                file("Library/Developer/CoreSimulator/Devices/A/data/b", modified: now - age * day),
                file("Library/Application Support/MobileSync/Backup/B/a", modified: now - age * day),
            ])
        }
        #expect(suggestions(in: tree(89)).isEmpty)
        #expect(suggestions(in: tree(90)).map(\.kind) == [.simulators])
        let all = suggestions(in: tree(180))
        #expect(Set(all.map(\.kind)) == [.simulators, .deviceBackups])
        #expect(all.first { $0.kind == .deviceBackups }?.items.first?.lastUse == now - 180 * day)
        // Without a date, nobody knows.
        #expect(suggestions(in: self.tree("/Users/me", [
            file("Library/Application Support/MobileSync/Backup/B/a", modified: 0)
        ])).isEmpty)
    }

    private func project(_ folder: String, modified: UInt32? = nil) -> [Item] {
        [
            file("\(folder)/node_modules/react/index.js", modified: recent), file("\(folder)/package.json", 900),
            file("\(folder)/main.js", 900, modified: modified),
        ]
    }

    @Test func oldProjectsCanDoWithoutTheirPackages() throws {
        let tree = tree("/Users/me", project("Code/Shop") + project("Code/Blog", modified: recent) + [
            file("Code/Tool/target/debug/tool"), file("Code/Tool/Cargo.toml", 900),
            file("Code/Kit/.build/debug/kit"), file("Code/Kit/Package.swift", 900),
            file("Code/Phone/Pods/Library/a"), file("Code/Phone/Podfile", 900),
            file("Code/Phone/.DS_Store", 6_000, modified: recent),
            // There's nothing to make these from.
            file("Code/Unknown/node_modules/a"), file("Code/Unknown/target/a"), file("Target/target/a"),
        ])
        #expect(paths(.oldProjects, in: tree) == [
            "/Users/me/Code/Kit/.build", "/Users/me/Code/Phone/Pods", "/Users/me/Code/Shop/node_modules",
            "/Users/me/Code/Tool/target",
        ])
        let items = suggestions(in: tree)[0].items
        #expect(items.map { tree.title(of: $0) }.sorted() == ["Kit", "Phone", "Shop", "Tool"])
        #expect(items.allSatisfy { $0.lastUse == old })
    }

    /// A change anywhere in a project counts, also in a part that has packages of its own.
    @Test func projectsInsideProjects() {
        let parts = tree("/Users/me", project("Shop") + project("Shop/api", modified: recent) + project("Shop/web"))
        #expect(paths(.oldProjects, in: parts) == ["/Users/me/Shop/web/node_modules"])
        // Packages have packages, too. They go together with the outermost ones.
        let nested = tree("/Users/me", project("Shop") + project("Shop/node_modules/react"))
        #expect(paths(.oldProjects, in: nested) == ["/Users/me/Shop/node_modules"])
    }

    /// Many programs are written with the same tools. They need what's in these folders.
    @Test(arguments: [
        "/Users/me/Applications/Editor.app/Contents/Resources/app", "/Applications/Editor.app/Contents/Resources/app",
        "/Applications/Server", "/Library/Tool", "/Users/me/Library/Application Support/Chat",
        "/Users/me/.vscode/extensions/python", "/Users/me/.config/yarn/global", "/opt/homebrew/lib/tool",
        "/usr/local/lib/tool", "/private/var/tool", "/Volumes/Old Mac/Applications/Server",
        "/Volumes/Old Mac/Users/me/Library/Application Support/Chat", "/Volumes/Old Mac/usr/local/lib/tool",
        "/Users/me/Documents/Old Mac/Library/Tool",
    ]) func programsKeepTheirPackages(folder: String) {
        #expect(suggestions(in: tree("/", project(folder))).isEmpty)
        // It makes no difference where the scan starts.
        let parts = folder.split(separator: "/").map(String.init)
        for count in 1..<parts.count {
            let root = "/" + parts[..<count].joined(separator: "/")
            #expect(suggestions(in: tree(root, project(parts[count...].joined(separator: "/")))).isEmpty, "in \(root)")
        }
    }

    @Test func projectsCanBeAnywhereElse() {
        for root in ["/Volumes/Work", "/Volumes/Work/Shops", "/Users/me/Code", "/Users/Shared", "/Users/me"] {
            #expect(paths(.oldProjects, in: tree(root, project("Shop"))) == ["\(root)/Shop/node_modules"])
        }
        #expect(paths(.oldProjects, in: tree("/Users/me/Shop", project(""))) == ["/Users/me/Shop/node_modules"])
        #expect(paths(.oldProjects, in: tree("/", project("Work/Shop"))) == ["/Work/Shop/node_modules"])
    }

    @Test func otherDisksHaveATrashAsWell() {
        #expect(paths(.trash, in: tree("/Volumes/Stick", [file(".Trashes/501/a")])) == ["/Volumes/Stick/.Trashes"])
        #expect(suggestions(in: tree("/Users/me", [file("Code/.Trashes/501/a")])).isEmpty)
    }

    @Test func smallThingsArentWorthIt() {
        let tree = tree("/Users/me", [
            file("Library/Caches/Small/a", 999_999), file("Library/Caches/Large/a", 1_000_000),
            file("Library/Caches/Larger/a", 3_000_000),
        ])
        let found = suggestions(in: tree)
        #expect(found.map(\.bytes) == [4_000_000])
        #expect(found.first?.items.map { tree.title(of: $0) } == ["Larger", "Large"])
        #expect(tree.suggestions(home: "/Users/me", metric: .allocated, at: now, minimumSize: 0).first?.items.count == 3)
    }

    @Test func whatComesBackIsFirst() {
        let found = suggestions(in: tree("/Users/me", [
            file(".Trash/a", 90_000_000), file("Library/Caches/Player/a", 2_000_000),
            file("Library/Caches/Homebrew/a", 3_000_000), file("Library/Application Support/MobileSync/Backup/B/a", 99_000_000),
            file("Library/Developer/CoreSimulator/Devices/C/data/a", 95_000_000),
        ]))
        #expect(found.map(\.kind) == [.downloads, .appCaches, .deviceBackups, .simulators, .trash])
        #expect(found.map(\.kind.comesBack) == [true, true, false, false, false])
        #expect(found.map(\.kind.canMoveToTrash) == [true, true, true, false, false])
    }

    @Test func nothingInTheTrashIsSuggestedAgain() throws {
        var tree = tree("/Users/me", [file("Library/Caches/Player/a"), file("Library/Caches/Other/a")] + project("Shop"))
        tree.removeExistingItem(try tree.id("Library/Caches/Player"))
        #expect(paths(.appCaches, in: tree) == ["/Users/me/Library/Caches/Other"])
        tree.removeExistingItem(try tree.id("Library/Caches"))
        tree.removeExistingItem(try tree.id("Shop/package.json"))
        #expect(suggestions(in: tree).isEmpty)
    }

    @Test func titlesOfBuilds() throws {
        for (name, title) in [
            ("Chess-abcdefghijklmnopqrstuvwxyzab", "Chess"), ("My-App-abcdefghijklmnopqrstuvwxyzab", "My-App"),
            ("ModuleCache.noindex", "ModuleCache.noindex"), ("-abcdefghijklmnopqrstuvwxyzab", "-abcdefghijklmnopqrstuvwxyzab"),
            ("Chess-Abcdefghijklmnopqrstuvwxyzab", "Chess-Abcdefghijklmnopqrstuvwxyzab"), ("Chess-abc", "Chess-abc"),
        ] {
            let tree = tree("/Users/me/Library/Developer/Xcode/DerivedData", [file("\(name)/a")])
            let item = try #require(suggestions(in: tree).first?.items.first)
            #expect(tree.title(of: item) == title)
        }
    }

    /// Names that mean something, in places where they don't.
    @Test(arguments: 1...20) func anyTree(seed: UInt64) {
        var generator = SeededGenerator(seed: seed)
        let names = [
            "Users", "me", "Library", "Caches", "Developer", "Xcode", "DerivedData", "iOS DeviceSupport", "CoreSimulator",
            "Devices", "data", "Containers", "Data", "JetBrains", "Google", "Homebrew", "node_modules", "package.json", ".build",
            "Package.swift", ".Trash", ".npm", "_cacache", "a", "b", "c.app",
        ]
        func contents(_ depth: Int) -> [Item] {
            names.filter { _ in Int.random(in: 0..<3, using: &generator) == 0 }.map { name in
                depth < 5 && Int.random(in: 0..<3, using: &generator) > 0
                    ? .folder(name, contents(depth + 1))
                    : .file(name, Int64.random(in: 0..<9_000_000, using: &generator), modified: Bool.random() ? old : recent)
            }
        }
        for root in ["/", "/Users", "/Users/me", "/Users/me/Library", "/Volumes/a", "/Applications"] {
            let tree = FileTree(root: root, contents(root.split(separator: "/").count))
            _ = suggestions(in: tree)
        }
    }
}
