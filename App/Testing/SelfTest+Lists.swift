#if DEBUG
import AppKit
import InventoryCore

extension SelfTest {
    /// Everything that the inspector can show.
    private enum Content: String, CaseIterable {
        case kinds, oneKind, ages, changes, largestFiles, suggestions, nothing
        case infoAboutEverything, infoAboutFile, infoAboutSeveral, twoCollected, manyCollected
    }

    /// Where the pointer can be. The note about a comparison is at the top of the map.
    private enum Place: CaseIterable {
        case note, map, list, endOfList

        func point(in size: CGSize) -> CGPoint {
            switch self {
            case .note: CGPoint(x: size.width - 334, y: size.height - 65)
            case .map: CGPoint(x: size.width / 2, y: size.height - 300)
            case .list: CGPoint(x: size.width - 134, y: size.height - 200)
            case .endOfList: CGPoint(x: size.width - 134, y: 60)
            }
        }
    }

    /// The app once froze on macOS 27 when a list in the inspector became just a little longer than the room for it, while
    /// the pointer was over something that changed as well. So this finds out how high the window has to be for each of
    /// the lists, and then goes from one to the other in windows that are almost high enough.
    ///
    /// With `--before` and `--after`, it only goes from one list to another.
    func testLists() async throws {
        let scanned = folder.appending(path: "Scanned", directoryHint: .isDirectory)
        let earlier = folder.appending(path: "Earlier.inventory")
        try await scan(scanned, writing: earlier)
        let window = try window
        try await openMenuOnMap()
        print("seed \(seed)")

        var random = RandomNumbers(state: seed)
        func pause(_ milliseconds: ClosedRange<Int>) async throws {
            try await Task.sleep(for: .milliseconds(Int.random(in: milliseconds, using: &random)))
        }
        func contents(_ argument: String) -> [Content] {
            Self.value(of: argument).flatMap(Content.init(rawValue:)).map { [$0] } ?? Content.allCases
        }
        let (before, after) = (contents("--before"), contents("--after"))

        /// How high the window has to be so that everything fits. Some lists always fit, or never.
        var heights: [Content: CGFloat] = [:]
        let (lowest, highest) = (CGFloat(540), CGFloat(1000))
        for content in Content.allCases where before.contains(content) || after.contains(content) {
            Watchdog.note("show \(content)")
            window.setContentSize(NSSize(width: 1024, height: lowest))
            show(content, earlier: earlier)
            try await pause(300...400)
            let height = lowest + (missingHeight(in: window) ?? 0)
            if height > lowest, height < highest { heights[content] = height }
        }
        print("  \(heights.map { "\($0.key) \(Int($0.value))" }.sorted().joined(separator: ", "))")

        var steps = 0
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            let (first, second) = (before.randomElement(using: &random)!, after.randomElement(using: &random)!)
            let place = Place.allCases.randomElement(using: &random)!
            let height = heights[second] ?? .random(in: lowest...800, using: &random)
            let missing = CGFloat(Int.random(in: -4...50, using: &random))
            let size = CGSize(width: 1024, height: max((height - missing).rounded(), lowest))
            let situation = "at height \(Int(size.height)), with the pointer over the \(place)"
            Watchdog.note("show \(first) \(situation)")
            window.setContentSize(size)
            Self.movePointer(to: place.point(in: size), in: window)
            show(first, earlier: earlier)
            try await pause(100...200)
            let point = place.point(in: size)
            Self.movePointer(to: CGPoint(x: point.x + 1, y: point.y), in: window)
            try await pause(20...60)
            Watchdog.note("show \(second) after \(first) \(situation)")
            show(second, earlier: earlier)
            try await pause(60...150)
            steps += 1
        }
        print("  \(steps) steps")
        Watchdog.note("the end")
    }

    /// VoiceOver does this without the pointer.
    private func openMenuOnMap() async throws {
        Watchdog.note("open a menu on the map")
        guard let map = Monkey.view(TreemapNSView.self, in: try window.contentView) else {
            throw Failure("There’s no map.")
        }
        var tile: NSAccessibilityElement? {
            map.accessibilityChildren()?.lazy.compactMap { $0 as? NSAccessibilityElement }
                .first { $0.accessibilityLabel() == "Film.mov" }
        }
        try await Self.wait("a tile on the map") { tile != nil }
        var commands: [String]?
        let observer = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil
        ) { note in
            nonisolated(unsafe) let menu = note.object as? NSMenu
            MainActor.assumeIsolated {
                commands = menu?.items.map(\.title)
                menu?.cancelTracking()
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        guard tile?.accessibilityPerformShowMenu() == true else { throw Failure("The tile doesn’t have a menu.") }
        try await Self.wait("its menu") { commands != nil }
        guard let commands, commands.contains(ItemAction.showInFinder.title), browser.selectedItems.count == 1 else {
            throw Failure("The menu has \(commands ?? []), for \(browser.selectedItems.count) items.")
        }
        browser.select(nil)
        print("  open a menu on the map: right")
    }

    /// Scans a folder with something for each list, and writes a file with what was there before.
    private func scan(_ scanned: URL, writing earlier: URL) async throws {
        let names = [
            "Film.mov", "Things.zip", "Picture.jpg", "Song.mp3", "Table.sqlite", "Library.dylib", "Letter.pdf", "Code.swift",
            "Something else",
        ]
        for (index, name) in names.enumerated() {
            try makeFile(scanned.appending(path: "Things/\(name)"), megabytes: 2 + index, age: Double(index * 200))
        }
        let caches = ["Caches/com.example.app/data", "Caches/Homebrew/tool.tar", "Developer/Xcode/DerivedData/App/App.o"]
        for name in caches { try makeFile(scanned.appending(path: "Library/\(name)"), megabytes: 2, age: 400) }
        UserDefaults.standard.register(defaults: ["homeFolder": DiskScanner.canonicalPath(scanned.filePath)])
        browser.open(scanned)
        try await Self.wait("the scan") { browser.canSave && !browser.isScanning && browser.suggestions != nil }
        guard let tree = browser.tree, browser.suggestions?.count == 3 else {
            throw Failure("There are \(browser.suggestions?.count ?? 0) suggestions instead of 3.")
        }
        try SavedScan(tree: tree, details: .init(name: "Scanned", date: .now - 3600)).write(to: earlier)
        for number in 1...70 { try makeFile(scanned.appending(path: "New/\(number).mov"), megabytes: 1, age: 0) }
        browser.rescan()
        try await Self.wait("another scan") { !browser.isScanning && browser.tree?.node(atPath: "New/70.mov", in: scanned) != nil }
    }

    private func makeFile(_ url: URL, megabytes: Int, age: Double) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: megabytes * 1_000_000).write(to: url)
        let date = Date.now - age * 24 * 60 * 60
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.filePath)
    }

    private func show(_ content: Content, earlier: URL) {
        guard let tree = browser.tree else { return }
        let folders = tree.children(of: .root)
        let things = folders.first { tree.name(of: $0) == "Things" } ?? .root
        let new = folders.first { tree.name(of: $0) == "New" } ?? .root
        browser.emptyCollected()
        if content != .changes { browser.stopComparing() }
        browser.options.coloring = content == .ages ? .modified : .kind
        browser.filter = content == .nothing ? FileFilter(minimumSize: 1 << 40) : FileFilter()
        switch content {
        case .kinds, .ages, .nothing:
            browser.display(.root)
            Inspector.show(.legend)
        case .oneKind:
            browser.display(new)
            Inspector.show(.legend)
        case .changes:
            browser.display(.root)
            Inspector.show(.legend)
            if browser.comparison == nil { browser.compare(with: earlier) }
        case .largestFiles: Inspector.show(.largest)
        case .suggestions: Inspector.show(.suggestions)
        case .infoAboutEverything:
            browser.select(nil)
            Inspector.show(.info)
        case .infoAboutFile:
            browser.select(tree.children(of: things).first)
            Inspector.show(.info)
        case .infoAboutSeveral:
            browser.select(tree.children(of: things))
            Inspector.show(.info)
        case .twoCollected: browser.collect(Array(tree.children(of: things).prefix(2)))
        case .manyCollected: browser.collect(tree.children(of: new))
        }
    }

    /// How much higher the window would have to be to show everything in the list at the right.
    private func missingHeight(in window: NSWindow) -> CGFloat? {
        func scrollViews(in view: NSView) -> [NSScrollView] {
            view.subviews.flatMap { scrollViews(in: $0) } + [view as? NSScrollView].compactMap(\.self)
        }
        let list = window.contentView.map(scrollViews)?.filter { $0.convert($0.bounds, to: nil).minX > 600 }
            .max { $0.frame.height < $1.frame.height }
        guard let list, let content = list.documentView else { return nil }
        return content.frame.height - list.contentView.bounds.height
    }
}

extension FileTree {
    fileprivate func node(atPath path: String, in folder: URL) -> NodeID? {
        node(atPath: DiskScanner.canonicalPath(folder.filePath) + "/" + path)
    }
}
#endif
