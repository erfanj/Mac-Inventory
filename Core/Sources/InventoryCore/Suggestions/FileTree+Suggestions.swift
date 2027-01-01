extension FileTree {
    /// Looks for things in well-known places that someone can probably do without. Nothing is read from the disk.
    ///
    /// - Parameters:
    ///   - home: The path of the person's home folder. Others are found if they're in /Users.
    ///   - now: The moment of the scan, in seconds since 1970.
    ///   - minimumSize: What's smaller isn't worth the trouble.
    /// - Returns: What comes back by itself comes first. Other than that, the largest first.
    public func suggestions(
        home: String, metric: SizeMetric, at now: UInt32, minimumSize: Int64 = 1_000_000
    ) -> [Suggestion] {
        var finder = SuggestionFinder(tree: self, metric: metric, now: now, minimumSize: minimumSize)
        finder.findPlaces(in: homes(including: home))
        finder.findTrash()
        finder.findOldProjects()
        return finder.found.map { kind, items in
            Suggestion(kind: kind, items: items.sorted { ($0.bytes, $1.id.index) > ($1.bytes, $0.id.index) })
        }
        .sorted { ($0.kind.comesBack ? 1 : 0, $0.bytes) > ($1.kind.comesBack ? 1 : 0, $1.bytes) }
    }

    /// What something in a suggestion is called, as far as names of files and folders tell.
    public func title(of item: Suggestion.Item) -> String {
        let name = name(of: item.owner)
        guard let folder = parent(of: item.owner), self.name(of: folder) == "DerivedData" else { return name }
        // Xcode adds 28 letters to the name of a project, so that projects with the same name can't mix up.
        let suffix = name.suffix(29)
        let isAdded = suffix.first == "-" && suffix.count == 29 && suffix.dropFirst().allSatisfy { ("a"..."z").contains($0) }
        return isAdded && name.count > 29 ? String(name.dropLast(29)) : name
    }

    /// The home folders that have to do with this scan: those in it, or the one that it's in.
    private func homes(including home: String) -> [Home] {
        let users = Array("Users".utf8)
        let root = rootPath.utf8.split(separator: UInt8(ascii: "/")).map(Array.init)
        var paths = [home.utf8.split(separator: UInt8(ascii: "/")).map(Array.init)]
        if root.count > 1, root[0] == users {
            paths.append(Array(root[..<2]))
        } else if let folder = node(atPath: "/Users") {
            paths += nodes[folder.index].children.filter { nodes[$0].isDirectory }.map { [users, Array(nameBytes(of: $0))] }
        }
        return Set(paths.filter { !$0.isEmpty }).compactMap { path in
            if path.count < root.count {
                return root.starts(with: path) ? Home(folder: 0, skipped: Array(root[path.count...])) : nil
            }
            let bytes = path.flatMap { [UInt8(ascii: "/")] + $0 }
            return node(atPath: bytes).map { Home(folder: $0.index, skipped: []) }
        }
    }
}

/// A home folder, or the part of it that was scanned.
private struct Home: Hashable {
    /// The home folder, or the scanned folder if that's further inside.
    let folder: Int
    /// The names on the way from the home folder to the scanned one.
    let skipped: [[UInt8]]
}

private struct SuggestionFinder {
    let tree: FileTree
    let metric: SizeMetric
    let now: UInt32
    let minimumSize: Int64

    var found: [Suggestion.Kind: [Suggestion.Item]] = [:]
    /// What belongs to a suggestion already, and the folders that lead there.
    private var (taken, opened): (Set<Int>, Set<Int>) = ([], [])

    init(tree: FileTree, metric: SizeMetric, now: UInt32, minimumSize: Int64) {
        (self.tree, self.metric, self.now, self.minimumSize) = (tree, metric, now, minimumSize)
    }

    private func isThere(_ index: Int) -> Bool {
        tree.nodes[index].flags.isDisjoint(with: [.removed, .synthetic, .mountPoint, .leftOut])
    }

    private func isOld(_ modified: UInt32, _ days: Int) -> Bool {
        FileAge.days(since: modified, at: now).map { $0 >= days } ?? false
    }

    private mutating func add(_ index: Int, to kind: Suggestion.Kind, owner: Int, lastUse: UInt32?) {
        let node = tree.nodes[index]
        let bytes = node.size(metric)
        // The scanned folder itself can't go to the Trash.
        guard bytes >= max(minimumSize, 1), index != 0, !opened.contains(index), !node.flags.contains(.systemProtected)
        else { return }
        var folder = index
        while folder != 0 {
            if taken.contains(folder) { return }
            folder = Int(tree.nodes[folder].parent)
        }
        taken.insert(index)
        folder = index
        while folder != 0, opened.insert(Int(tree.nodes[folder].parent)).inserted { folder = Int(tree.nodes[folder].parent) }
        found[kind, default: []].append(
            Suggestion.Item(id: NodeID(index), owner: NodeID(owner), bytes: bytes, lastUse: lastUse))
    }

    // MARK: Well-known places

    mutating func findPlaces(in homes: [Home]) {
        for home in homes {
            for place in SuggestionRules.places {
                for index in items(at: place.path, in: home) {
                    let node = tree.nodes[index]
                    if place.exceptions.contains(where: { SuggestionRules.fits(tree.nameBytes(of: index), $0) }) { continue }
                    if let age = place.minimumAge, !isOld(node.modified, age) { continue }
                    var owner = index
                    for _ in 0..<place.ownerDistance { owner = Int(tree.nodes[owner].parent) }
                    add(index, to: place.kind, owner: owner, lastUse: place.minimumAge.map { _ in node.modified })
                }
            }
        }
    }

    private func items(at path: [[UInt8]], in home: Home) -> [Int] {
        guard path.count > home.skipped.count, zip(home.skipped, path).allSatisfy({ SuggestionRules.fits($0, $1) })
        else { return [] }
        var items = [home.folder]
        for pattern in path[home.skipped.count...] {
            items = items.flatMap { folder in
                tree.nodes[folder].children.filter {
                    isThere($0) && SuggestionRules.fits(tree.nameBytes(of: $0), pattern)
                }
            }
        }
        return items
    }

    /// Other disks have a Trash of their own, with a folder for each person.
    mutating func findTrash() {
        guard tree.rootPath.hasPrefix("/Volumes/"), let trash = tree.node(atPath: tree.rootPath + "/.Trashes") else { return }
        add(trash.index, to: .trash, owner: trash.index, lastUse: nil)
    }

    // MARK: Projects

    /// Looks for projects that nobody has worked on for a while, and for what a tool can make again in them.
    mutating func findOldProjects() {
        // Programs also have packages that they need to run, for example inside an app, or for the extensions of an editor.
        var path = tree.rootPath.utf8.split(separator: UInt8(ascii: "/")).map(Array.init)[...]
        if path.count > 1, path.first == Array("Volumes".utf8) { path = path.dropFirst(2) }
        if let first = path.first, SuggestionRules.systemFolders.contains(first) { return }
        if path.contains(where: { SuggestionRules.belongsToPrograms($0) || KindCatalog.isPackage(name: $0) }) { return }
        let isDisk = path.isEmpty

        var stack = [0]
        while let folder = stack.popLast() {
            var (folders, files): ([Int: Int], Set<Int>) = ([:], [])
            var lastUse: UInt32 = 0
            for index in tree.nodes[folder].children where isThere(index) {
                let (node, name) = (tree.nodes[index], tree.nameBytes(of: index))
                if node.isDirectory, let position = SuggestionRules.projectFolders.firstIndex(where: {
                    name.elementsEqual($0.name)
                }) {
                    folders[position] = index
                    continue
                }
                if !node.isDirectory, let position = SuggestionRules.projectFolders.firstIndex(where: {
                    name.elementsEqual($0.source)
                }) {
                    files.insert(position)
                }
                // Finder leaves this behind when someone just looks at a folder.
                if !name.elementsEqual(".DS_Store".utf8) { lastUse = max(lastUse, node.modified) }
                if node.childCount > 0, !node.flags.contains(.package), !SuggestionRules.belongsToPrograms(name),
                    folder != 0 || !isDisk || !SuggestionRules.systemFolders.contains(Array(name))
                {
                    stack.append(index)
                }
            }
            for (position, index) in folders where files.contains(position) && isOld(lastUse, SuggestionRules.oldUse) {
                add(index, to: .oldProjects, owner: folder, lastUse: lastUse)
            }
        }
    }
}
