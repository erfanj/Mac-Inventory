// Temporary: finds out how thousands of folders can be opened in an outline view without a freeze.
import AppKit

final class Item: NSObject {
    let name: String
    let children: [Item]
    init(_ name: String, _ children: [Item] = []) { (self.name, self.children) = (name, children) }
}

final class Cell: NSTableCellView {
    let name = NSTextField(labelWithString: ""), size = NSTextField(labelWithString: "12 KB"), icon = NSImageView(), bar = NSView()
    init() {
        super.init(frame: .zero)
        bar.wantsLayer = true
        for view in [icon, name, size, bar] { addSubview(view) }
        icon.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        (textField, imageView) = (name, icon)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        icon.frame = CGRect(x: 1, y: 6, width: 18, height: 18)
        let width = size.intrinsicContentSize.width, height = name.intrinsicContentSize.height
        size.frame = CGRect(x: bounds.width - width, y: 4, width: width, height: height)
        name.frame = CGRect(x: 24, y: 4, width: max(0, bounds.width - 34 - width), height: height)
        bar.frame = CGRect(x: 24, y: bounds.height - 7, width: 50, height: 3)
    }
}

@MainActor var calls: [String] = []

final class Outline: NSOutlineView {
    override func expandItem(_ item: Any?, expandChildren: Bool) {
        calls.append("expandItem(\((item as? Item)?.name ?? "nil"), expandChildren: \(expandChildren))")
        super.expandItem(item, expandChildren: expandChildren)
    }
    override func expandItem(_ item: Any?) {
        calls.append("expandItem(\((item as? Item)?.name ?? "nil"))")
        super.expandItem(item)
    }
    override func collapseItem(_ item: Any?, collapseChildren: Bool) {
        calls.append("collapseItem(\((item as? Item)?.name ?? "nil"), collapseChildren: \(collapseChildren))")
        super.collapseItem(item, collapseChildren: collapseChildren)
    }
    override func collapseItem(_ item: Any?) {
        calls.append("collapseItem(\((item as? Item)?.name ?? "nil"))")
        super.collapseItem(item)
    }
}

@MainActor final class Source: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let root: Item
    init(_ root: Item) { self.root = root }
    func outlineView(_ view: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? Item ?? root).children.count }
    func outlineView(_ view: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { (item as? Item ?? root).children[index] }
    func outlineView(_ view: NSOutlineView, isItemExpandable item: Any) -> Bool { !(item as! Item).children.isEmpty }
    func outlineView(_ view: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("file")
        let cell = view.makeView(withIdentifier: id, owner: nil) as? Cell ?? Cell()
        cell.identifier = id
        cell.name.stringValue = (item as! Item).name
        return cell
    }
}

@MainActor final class Bench {
    let window = NSWindow(
        contentRect: CGRect(x: 100, y: 100, width: 320, height: 600), styleMask: [.titled, .resizable], backing: .buffered,
        defer: false)
    let scrollView = NSScrollView()
    var outline = Outline()
    var source = Source(Item("root"))

    init() {
        window.contentView = scrollView
        scrollView.hasVerticalScroller = true
        window.makeKeyAndOrderFront(nil)
    }

    /// Lots of folders with files in them come first, then lots of files.
    func prepare(_ folders: Int, files: Int = 50_000) async {
        outline = Outline()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowHeight = 30
        outline.allowsMultipleSelection = true
        source = Source(Item(
            "root",
            (0..<folders).map { folder in
                Item("Folder \(folder)", (0..<10).map { index in
                    index == 0 ? Item("Inner \(folder)", [Item("Deep \(folder)")]) : Item("File \(folder) \(index)")
                })
            } + (0..<files).map { Item("File \($0)") }))
        outline.dataSource = source
        outline.delegate = source
        scrollView.documentView = outline
        window.makeFirstResponder(outline)
        try? await Task.sleep(for: .milliseconds(300))
    }

    func show() {
        window.layoutIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }

    /// Whether the rows are those that have to be there.
    func check(_ rows: Int) -> String {
        var problems: [String] = []
        if outline.numberOfRows != rows { problems.append("\(outline.numberOfRows) rows and not \(rows)") }
        var visible = 0
        outline.enumerateAvailableRowViews { view, row in
            visible += 1
            let cell = (view.view(atColumn: 0) as? Cell)?.name.stringValue, item = (self.outline.item(atRow: row) as? Item)?.name
            if cell != item { problems.append("row \(row) shows \(cell ?? "nothing") and not \(item ?? "nothing")") }
        }
        if visible == 0 { problems.append("no visible rows") }
        if window.firstResponder !== outline { problems.append("lost the focus") }
        return problems.isEmpty ? "right" : problems.prefix(3).joined(separator: ", ")
    }

    func measure(_ name: String, _ folders: Int, rows: Int, _ action: () -> Void) async {
        let start = ContinuousClock.now
        action()
        let done = ContinuousClock.now
        show()
        let shown = ContinuousClock.now
        try? await Task.sleep(for: .milliseconds(400))
        print("\(folders) folders, \(name): \(done - start), then \(shown - done), \(check(rows))")
        fflush(stdout)
    }

    func inOneUpdate(_ action: () -> Void) {
        outline.beginUpdates()
        action()
        outline.endUpdates()
    }
    func hidden(_ action: () -> Void) {
        outline.isHidden = true
        action()
        outline.isHidden = false
    }
    func away(_ action: () -> Void) {
        scrollView.documentView = nil
        action()
        scrollView.documentView = outline
    }
    func still(_ action: () -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            action()
        }
    }

    func run() async {
        let ways: [(String, (() -> Void) -> Void)] = [
            ("as now", { $0() }), ("in one update", inOneUpdate), ("hidden", hidden), ("away", away), ("still", still),
            ("hidden in one update", { action in self.hidden { self.inOneUpdate(action) } }),
        ]
        let plan: [(Int, Set<String>)] = [
            (300, Set(ways.map(\.0))), (2500, ["in one update", "hidden", "away", "hidden in one update"]),
        ]
        for (count, names) in plan {
            for (name, way) in ways where names.contains(name) {
                let (closed, open) = (count + 50_000, count * 12 + 50_000)
                await prepare(count)
                await measure("\(name), everything", count, rows: open) { way { outline.expandItem(nil, expandChildren: true) } }
                await measure("\(name), close everything", count, rows: closed) {
                    way { outline.collapseItem(nil, collapseChildren: true) }
                }
                await prepare(count)
                await measure("\(name), one by one", count, rows: open) {
                    way {
                        for folder in source.root.children.prefix(count) {
                            outline.expandItem(folder)
                            outline.expandItem(folder.children[0])
                        }
                    }
                }
                await measure("\(name), reload and one by one", count, rows: open) {
                    outline.reloadData()
                    way {
                        for folder in source.root.children.prefix(count) {
                            outline.expandItem(folder)
                            outline.expandItem(folder.children[0])
                        }
                    }
                }
            }
        }
        for name in ["in one update", "hidden in one update", "away"] {
            await prepare(20_000, files: 0)
            let way = ways.first { $0.0 == name }!.1
            await measure("\(name), everything", 20_000, rows: 240_000) { way { outline.expandItem(nil, expandChildren: true) } }
        }

        // What people do for that.
        await prepare(3, files: 10)
        outline.selectRowIndexes([1], byExtendingSelection: false)
        calls = []
        for (key, character) in [("right", "\u{F703}"), ("left", "\u{F702}")] {
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.option, .numericPad, .function],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: character, charactersIgnoringModifiers: character, isARepeat: false,
                keyCode: key == "right" ? 124 : 123)
            {
                window.sendEvent(event)
            }
            print("option and \(key): \(calls), \(outline.numberOfRows) rows")
            calls = []
        }
        for _ in 1...2 {
            let frame = outline.frameOfOutlineCell(atRow: 2)
            let place = outline.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
            let events = [NSEvent.EventType.leftMouseDown, .leftMouseUp].compactMap { type in
                NSEvent.mouseEvent(
                    with: type, location: place, modifierFlags: .option, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            NSApp.postEvent(events[1], atStart: false)
            window.sendEvent(events[0])
            try? await Task.sleep(for: .milliseconds(500))
            print("option and a click: \(calls), \(outline.numberOfRows) rows")
            calls = []
        }
    }
}

NSApplication.shared.setActivationPolicy(.regular)
NSApp.activate()
Task { @MainActor in
    await Bench().run()
    exit(0)
}
NSApp.run()
