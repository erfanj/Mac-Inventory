#if DEBUG
import AppKit
import InventoryCore

extension SelfTest {
    /// Everything that the inspector can show.
    private enum Content: CaseIterable {
        case kinds, oneKind, ages, changes, largestFiles, suggestions, nothing
        case infoAboutEverything, infoAboutFile, infoAboutSeveral, twoCollected, manyCollected
    }

    /// When a list in the inspector became longer than the room for it, the app once froze on macOS 27. That depended on
    /// the height of the window, on what was there before, and on where the pointer was. So this tries a lot of that.
    func testLists() async throws {
        let scanned = folder.appending(path: "Scanned", directoryHint: .isDirectory)
        let earlier = folder.appending(path: "Earlier.inventory")
        try await scan(scanned, writing: earlier)
        let window = try window
        NSApp.activate()
        print("seed \(seed)")

        var random = RandomNumbers(state: seed)
        var (content, steps) = (Content.kinds, 0)
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            let before = content
            content = .allCases.randomElement(using: &random)!
            var height = CGFloat.random(in: 540...800, using: &random).rounded()
            let point = CGPoint(x: .random(in: 300...1020, using: &random), y: .random(in: 5...(height - 5), using: &random))
            let place = "\(Int(point.x)), \(Int(point.y))"
            Watchdog.note("show \(content) after \(before), at height \(Int(height)), with the pointer at \(place)")
            window.setContentSize(NSSize(width: 1024, height: height))
            Self.movePointer(to: point, in: window)
            show(content, earlier: earlier)
            try await Task.sleep(for: .milliseconds(.random(in: 30...120, using: &random)))

            // It's most difficult if everything is almost exactly as high as the room for it.
            if let missing = missingHeight(in: window) {
                height = min(max(height + missing + .random(in: -2...2, using: &random), 540), 1200)
                Watchdog.note("show \(content) at height \(height), with the pointer at \(place)")
                window.setContentSize(NSSize(width: 1024, height: height))
                Self.movePointer(to: CGPoint(x: point.x - 1, y: point.y), in: window)
                try await Task.sleep(for: .milliseconds(.random(in: 30...120, using: &random)))
            }
            steps += 1
        }
        print("  \(steps) steps")
        Watchdog.note("the end")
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
