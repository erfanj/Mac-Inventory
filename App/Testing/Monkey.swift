#if DEBUG
import AppKit
import InventoryCore

/// Uses a window like someone in a great hurry who doesn't know what anything is for.
///
/// It makes, changes and throws away files as well, but only its own.
@MainActor
final class Monkey {
    private let browser: Browser
    private let window: NSWindow
    /// Where its files are. Nil if it should only look at things.
    private let folder: URL?
    private var random: RandomNumbers
    /// Whether files have changed without the app knowing about it.
    private var hasSecrets = false
    private var fileCount = 0
    private(set) var steps = 0

    private enum Action: CaseIterable {
        case selectOne, selectSeveral, selectNothing, selectParent, reveal
        case zoomIn, zoomOut, display, goBack, goForward
        case changeMetric, openPackages, showFreeSpace, showOtherSpace, showTitles, changeOrder, changeColoring
        case highlight, filter, search, compare, stopComparing
        case rescan, rescanFolder, stopScanning
        case collect, uncollect, emptyCollected
        case moveToTrash, answer, undo, redo, changeFiles
        case resize, switchTab, toggleInspector, changeAppearance
        case movePointer, clickMap, doubleClickMap, moveOverMap, pressKey, openRow, closeRow, selectRow, scroll
    }

    init(browser: Browser, window: NSWindow, folder: URL?, seed: UInt64) {
        (self.browser, self.window, self.folder) = (browser, window, folder)
        random = RandomNumbers(state: seed)
    }

    /// - Parameter pauses: How long it can wait after doing something, in milliseconds.
    func run(for duration: Duration, pauses: [Int] = [0, 0, 1, 5, 20, 100, 300]) async throws {
        let end = ContinuousClock.now + duration
        while ContinuousClock.now < end {
            let action = Action.allCases.randomElement(using: &random)!
            steps += 1
            Watchdog.note("\(action)")
            try perform(action)
            try check("after \(action)")
            try await Task.sleep(for: .milliseconds(pauses.randomElement(using: &random)!))
            try check("a moment after \(action)")
        }
        Watchdog.note("the end")
    }

    // MARK: Checking

    /// Whatever happens, a window never shows something that isn't there.
    private func check(_ moment: String) throws {
        guard let tree = browser.tree, !browser.isPreview else { return }
        func isThere(_ id: NodeID) -> Bool {
            id.index < tree.nodes.count && (tree.ancestors(of: id) + [id]).allSatisfy { !tree[$0].flags.contains(.removed) }
        }
        func demand(_ condition: Bool, _ what: String) throws {
            if !condition { throw SelfTest.Failure("\(what) \(moment), in step \(steps).") }
        }
        try demand(isThere(browser.displayed), "The displayed folder isn’t there")
        try demand(browser.selectedItems.allSatisfy(isThere), "A selected item isn’t there")
        try demand(browser.collected.items.allSatisfy(isThere), "A collected item isn’t there")
        try demand(Set(browser.selectedItems).count == browser.selectedItems.count, "Something is selected twice")
        let group = browser.selectedItems.count > 1 ? ItemGroup(browser.selectedItems, in: tree) : nil
        try demand(browser.selectedGroup == group, "The size of all selected items is wrong")
    }

    /// Waits until nothing is going on any more, and compares what's in the window with what's on the disk.
    func finish() async throws {
        browser.trashCandidate = nil
        if hasSecrets {
            try await SelfTest.wait("the running scan") { !self.browser.isScanning }
            browser.rescan()
        }
        try await SelfTest.wait("the last scan") { !self.browser.isScanning }
        await browser.trashTask?.value
        await browser.lastMove?.value
        try await SelfTest.wait("another scan") { !self.browser.isScanning }
        browser.problem = nil
        guard let tree = browser.tree, let folder else { return }
        try check("at the end")

        let fresh = try await DiskScanner(path: folder.path(percentEncoded: false)).run().tree
        let (shown, found) = (Self.contents(of: tree), Self.contents(of: fresh))
        let wrong = Set(shown.keys).union(found.keys).filter { shown[$0] != found[$0] }.sorted()
        guard wrong.isEmpty else {
            let examples = wrong.prefix(10).map { "  \($0): \(shown[$0] ?? "nothing"), really \(found[$0] ?? "nothing")" }
            throw SelfTest.Failure("\(wrong.count) items are wrong:\n\(examples.joined(separator: "\n"))")
        }
    }

    private static func contents(of tree: FileTree) -> [String: String] {
        var (result, stack) = ([String: String](), [NodeID.root])
        while let id = stack.popLast() {
            result[tree.path(of: id)] = "\(tree[id].allocated) \(tree[id].logical) \(tree[id].fileCount)"
            stack += tree.children(of: id)
        }
        return result
    }

    // MARK: Doing something

    private func perform(_ action: Action) throws {
        switch action {
        case .selectOne: browser.select(anyItem())
        case .selectSeveral: browser.select((0..<Int.random(in: 2...30, using: &random)).compactMap { _ in anyItem() }.unique)
        case .selectNothing: browser.select(nil)
        case .selectParent: browser.selectParent()
        case .reveal: browser.reveal((0..<Int.random(in: 1...5, using: &random)).compactMap { _ in anyItem() }.unique)

        case .zoomIn: browser.zoomIn()
        case .zoomOut: browser.zoomOut()
        case .display: if let id = anyItem() { browser.display(id) }
        case .goBack: browser.goBack()
        case .goForward: browser.goForward()

        case .changeMetric: browser.options.metric = browser.options.metric == .allocated ? .logical : .allocated
        case .openPackages: browser.options.opensPackages.toggle()
        case .showFreeSpace: browser.options.showsFreeSpace.toggle()
        case .showOtherSpace: browser.options.showsOtherSpace.toggle()
        case .showTitles: browser.options.showsTitles.toggle()
        case .changeOrder: browser.options.order = .allCases.randomElement(using: &random)!
        case .changeColoring: browser.options.coloring = .allCases.randomElement(using: &random)!

        case .highlight: highlightSomething()
        case .filter:
            browser.filter.minimumSize = (FileFilter.sizes + [0, 200_000]).randomElement(using: &random)
            browser.filter.age = Bool.random(using: &random) ? nil : FileFilter.ages.randomElement(using: &random)
            if Bool.random(using: &random) { browser.filter = FileFilter() }
        case .search: browser.searchText = ["", "", "a", "file", "ö", "photo 1", "x y z"].randomElement(using: &random)!
        case .compare:
            if let folder, browser.canSave, let tree = browser.tree, let target = browser.target {
                let file = folder.deletingLastPathComponent().appending(path: "Earlier.inventory")
                if Bool.random(using: &random) || !FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
                    try SavedScan(tree: tree, details: .init(name: target.name, date: target.date ?? .now)).write(to: file)
                }
                browser.compare(with: file)
            }
        case .stopComparing: browser.stopComparing()

        case .rescan: if folder != nil { browser.rescan() }
        case .rescanFolder: if folder != nil, let id = anyItem() { browser.perform(.rescan, on: [id]) }
        // The first scan has to go on, or there's nothing left to play with.
        case .stopScanning: if browser.tree != nil, !browser.isPreview { browser.stopScanning() }

        case .collect: browser.perform(.collect, on: browser.selectedItems)
        case .uncollect: browser.removeFromCollected(Array(browser.collected.items.shuffled(using: &random).prefix(3)))
        case .emptyCollected: if Int.random(in: 0..<5, using: &random) == 0 { browser.emptyCollected() }

        case .moveToTrash:
            guard folder != nil else { break }
            let items = Bool.random(using: &random) ? browser.selectedItems : [anyItem()].compactMap(\.self)
            if items.count < 8 { browser.perform(.moveToTrash, on: items) }
        case .answer:
            browser.problem = nil
            guard let candidate = browser.trashCandidate else { break }
            browser.trashCandidate = nil
            if Int.random(in: 0..<4, using: &random) > 0 {
                browser.moveToTrash(candidate.items, treeRevision: candidate.treeRevision)
            }
        case .undo: if browser.undoManager?.canUndo == true { browser.undoManager?.undo() }
        case .redo: if browser.undoManager?.canRedo == true { browser.undoManager?.redo() }
        case .changeFiles: try changeFiles()

        case .resize:
            window.setContentSize(
                NSSize(width: .random(in: 860...1500, using: &random), height: .random(in: 540...1000, using: &random)))
        case .switchTab: Inspector.show(.allCases.randomElement(using: &random)!)
        case .toggleInspector: UserDefaults.standard.set(Bool.random(using: &random), forKey: Inspector.isShownKey)
        case .changeAppearance:
            NSApp.appearance = NSAppearance(named: Bool.random(using: &random) ? .aqua : .darkAqua)

        case .movePointer:
            let size = window.contentView?.bounds.size ?? .zero
            let point = CGPoint(
                x: .random(in: 0...max(size.width, 1), using: &random), y: .random(in: 0...max(size.height, 1), using: &random))
            SelfTest.movePointer(to: point, in: window)
        case .clickMap: clickMap(count: 1)
        case .doubleClickMap: clickMap(count: 2)
        case .moveOverMap: if let map, let event = mouseEvent(.mouseMoved, in: map) { map.mouseMoved(with: event) }
        case .pressKey: pressKey()
        case .openRow: changeRow { outline, item in outline.expandItem(item) }
        case .closeRow: changeRow { outline, item in outline.collapseItem(item) }
        case .selectRow:
            guard let outline, outline.numberOfRows > 0 else { break }
            let rows = (0..<Int.random(in: 1...3, using: &random)).map { _ in
                Int.random(in: 0..<outline.numberOfRows, using: &random)
            }
            outline.selectRowIndexes(IndexSet(rows), byExtendingSelection: Bool.random(using: &random))
        case .scroll:
            guard let outline, outline.numberOfRows > 0 else { break }
            outline.scrollRowToVisible(.random(in: 0..<outline.numberOfRows, using: &random))
        }
    }

    /// Anything in the tree, or sometimes an item that's just been removed from it.
    private func anyItem() -> NodeID? {
        guard let tree = browser.tree, !browser.isPreview else { return nil }
        // Going down from the top also finds folders with few files in them.
        var id = NodeID.root
        for _ in 0..<Int.random(in: 1...6, using: &random) {
            guard let next = tree.children(of: id).randomElement(using: &random) else { break }
            id = next
        }
        return id == .root ? nil : id
    }

    private func highlightSomething() {
        switch browser.coloring {
        case .kind:
            let kinds = browser.tree?.kinds ?? []
            browser.toggleHighlight(
                Bool.random(using: &random) || kinds.isEmpty
                    ? .category(.allCases.randomElement(using: &random)!) : .kind(kinds.randomElement(using: &random)!))
        case .age: browser.toggleHighlight(.age(.allCases.randomElement(using: &random)!))
        case .change: browser.toggleHighlight(.change(.allCases.randomElement(using: &random)!))
        }
    }

    // MARK: Files

    /// Makes some folders and files of all kinds.
    func makeFiles(_ count: Int) throws {
        for _ in 0..<count { try makeFile() }
        hasSecrets = false
    }

    private func makeFile() throws {
        guard let folder else { return }
        fileCount += 1
        let places = [
            "", "A", "A/Photos", "A/Photos/2024", "B", "B/Deep/Deeper/Deepest", "Ünïcödé", "Tool.app/Contents/MacOS",
            "Library.photoslibrary/originals/0", "Empty",
        ]
        let endings = ["mov", "jpg", "mp3", "pdf", "zip", "swift", "sqlite", "dylib", ""]
        let place = folder.appending(path: places.randomElement(using: &random)!, directoryHint: .isDirectory)
        let ending = endings.randomElement(using: &random)!
        let file = place.appending(path: "file \(fileCount)" + (ending.isEmpty ? "" : ".\(ending)"))
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data(repeating: 7, count: .random(in: 1...400_000, using: &random)).write(to: file)
        let age = TimeInterval.random(in: 0...2000, using: &random) * 24 * 60 * 60
        try FileManager.default.setAttributes(
            [.modificationDate: Date.now - age], ofItemAtPath: file.path(percentEncoded: false))
    }

    /// Changes something on the disk that the app doesn't know about.
    private func changeFiles() throws {
        guard let folder, let tree = browser.tree, !browser.isPreview else { return }
        hasSecrets = true
        for _ in 0..<Int.random(in: 1...5, using: &random) {
            guard let id = anyItem(), !tree[id].flags.contains(.removed) else { continue }
            let url = tree.url(of: id)
            switch Int.random(in: 0..<4, using: &random) {
            case 0: try? FileManager.default.removeItem(at: url)
            case 1: try? FileManager.default.moveItem(at: url, to: folder.appending(path: "moved \(fileCount)"))
            case 2: if !tree[id].isDirectory { try? Data(repeating: 1, count: 300_000).write(to: url) }
            default: try makeFile()
            }
            fileCount += 1
        }
    }

    // MARK: Views

    private var map: TreemapNSView? { Self.view(TreemapNSView.self, in: window.contentView) }
    private var outline: NSOutlineView? { Self.fileList(in: window) }

    /// The inspector has lists, too, and macOS makes them in the same way.
    static func fileList(in window: NSWindow) -> NSOutlineView? {
        view(NSOutlineView.self, in: window.contentView) { $0.accessibilityIdentifier() == "files" }
    }

    static func view<Wanted: NSView>(
        _ type: Wanted.Type, in view: NSView?, where isWanted: (Wanted) -> Bool = { _ in true }
    ) -> Wanted? {
        guard let view else { return nil }
        if let wanted = view as? Wanted, isWanted(wanted) { return wanted }
        for child in view.subviews { if let wanted = Self.view(type, in: child, where: isWanted) { return wanted } }
        return nil
    }

    private func changeRow(_ change: (NSOutlineView, Any) -> Void) {
        guard let outline, outline.numberOfRows > 0 else { return }
        if let item = outline.item(atRow: .random(in: 0..<outline.numberOfRows, using: &random)) { change(outline, item) }
    }

    private func mouseEvent(_ type: NSEvent.EventType, in view: NSView, count: Int = 0) -> NSEvent? {
        guard view.bounds.width > 1, view.bounds.height > 1 else { return nil }
        let point = CGPoint(
            x: .random(in: 0..<view.bounds.width, using: &random), y: .random(in: 0..<view.bounds.height, using: &random))
        let modifiers: NSEvent.ModifierFlags = Int.random(in: 0..<4, using: &random) == 0 ? .command : []
        return NSEvent.mouseEvent(
            with: type, location: view.convert(point, to: nil), modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: count, pressure: 1)
    }

    private func clickMap(count: Int) {
        guard let map, let event = mouseEvent(.leftMouseDown, in: map, count: count) else { return }
        map.mouseDown(with: event)
    }

    private func pressKey() {
        guard let map else { return }
        let commands = [
            #selector(NSResponder.moveLeft), #selector(NSResponder.moveRight), #selector(NSResponder.moveUp),
            #selector(NSResponder.moveDown), #selector(NSResponder.moveLeftAndModifySelection),
            #selector(NSResponder.moveDownAndModifySelection), #selector(NSResponder.insertNewline),
            #selector(NSResponder.cancelOperation),
        ]
        // Escape would end the first scan.
        if !browser.isPreview { map.doCommand(by: commands.randomElement(using: &random)!) }
    }
}

/// The same numbers every time, if it starts with the same one.
struct RandomNumbers: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var number = state
        number = (number ^ (number >> 30)) &* 0xBF58_476D_1CE4_E5B9
        number = (number ^ (number >> 27)) &* 0x94D0_49BB_1331_11EB
        return number ^ (number >> 31)
    }
}

extension Array where Element: Hashable {
    fileprivate var unique: [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
#endif
