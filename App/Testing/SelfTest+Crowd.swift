#if DEBUG
import AppKit
import InventoryCore
import Synchronization

/// Some people have folders with an enormous number of files in them.
extension SelfTest {
    /// Does everything that people can do with all files of such a folder at once. Nothing may take so long that they'd
    /// think that the app hangs.
    func testCrowd() async throws {
        let crowd = folder.appending(path: "Crowd", directoryHint: .isDirectory)
        let count = Self.value(of: "--files").flatMap { Int($0) } ?? 50_000
        try await Self.makeCrowd(count, in: crowd)
        let window = try window

        func act(_ activity: String, _ action: () throws -> Void) async throws {
            Watchdog.note(activity)
            try action()
            try await Task.sleep(for: .milliseconds(1200))
        }
        func findOutline() throws -> NSOutlineView {
            guard let outline = Monkey.view(NSOutlineView.self, in: window.contentView) else { throw Failure("No list.") }
            return outline
        }

        try await act("scan") { browser.open(crowd) }
        try await Self.wait("the scan", for: .seconds(120)) { browser.canSave && !browser.isScanning }
        try await Task.sleep(for: .seconds(1))
        print("  \(browser.tree?.nodes.count ?? 0) items")
        let outline = try findOutline()
        let earlier = folder.appending(path: "Earlier.inventory")
        let item = browser.tree?.children(of: .root).first { browser.tree?[$0].isDirectory == false }

        func lookAtEverything(_ situation: String) async throws {
            for order in [ViewOptions.Order.name, .modified, .size] {
                try await act("sort by \(order)\(situation)") { browser.options.order = order }
            }
            try await act("measure the length\(situation)") { browser.options.metric = .logical }
            try await act("measure the size\(situation)") { browser.options.metric = .allocated }
            try await act("color by date\(situation)") { browser.options.coloring = .modified }
            try await act("color by kind\(situation)") { browser.options.coloring = .kind }
            try await act("filter\(situation)") { browser.filter.age = FileFilter.ages.first }
            try await act("stop filtering\(situation)") { browser.filter = FileFilter() }
            try await act("search\(situation)") { browser.searchText = "img" }
            try await act("stop searching\(situation)") { browser.searchText = "" }
            try await act("resize the window\(situation)") { window.setContentSize(NSSize(width: 1000, height: 640)) }
            try await act("update the menus\(situation)") { NSApp.mainMenu?.items.forEach { $0.submenu?.update() } }
        }
        try await lookAtEverything("")
        try await act("select one") { browser.select(item) }
        try await act("select all") { outline.selectAll(nil) }
        guard browser.selectedItems.count > count else { throw Failure("Only \(browser.selectedItems.count) selected.") }
        try await lookAtEverything(" while all is selected")
        try await act("look at all") { browser.perform(.quickLook, on: browser.selectedItems) }
        try await act("stop looking") { browser.previewURL = nil }
        try await act("collect all") { browser.perform(.collect, on: browser.selectedItems) }
        try await act("select one while all is collected") { browser.select(item) }
        try await act("go through the tabs") { Inspector.show(.largest) }
        try await act("show the collected items") { Inspector.show(.info) }
        try await act("collect nothing") { browser.emptyCollected() }

        try await act("open all folders") { outline.expandItem(nil, expandChildren: true) }
        print("  \(outline.numberOfRows) rows")
        for row in [20_000, 5, outline.numberOfRows - 1, 300, 41_000] {
            try await act("scroll") { outline.scrollRowToVisible(min(row, outline.numberOfRows - 1)) }
        }
        try await act("sort while all folders are open") { browser.options.order = .name }
        try await act("scan again while all folders are open") { browser.rescan() }
        try await Self.wait("another scan", for: .seconds(120)) { !browser.isScanning }
        try await Task.sleep(for: .seconds(1))
        try await act("close all folders") { outline.collapseItem(nil, collapseChildren: true) }

        try await act("save") {
            guard let tree = browser.tree else { return }
            try SavedScan(tree: tree, details: .init(name: "Crowd", date: .now - 5)).write(to: earlier)
        }
        try await act("compare") { browser.compare(with: earlier) }
        try await act("stop comparing") { browser.stopComparing() }

        // Finder takes a while for each file, so these are only some of them.
        let some = Array((browser.tree?.children(of: .root) ?? []).prefix(2000))
        try await act("ask about the Trash") { browser.perform(.moveToTrash, on: some) }
        guard let candidate = browser.trashCandidate else { throw Failure("Nobody asked about the Trash.") }
        try await act("move to the Trash") {
            browser.trashCandidate = nil
            browser.moveToTrash(candidate.items, treeRevision: candidate.treeRevision)
        }
        await browser.lastMove?.value
        guard browser.problem == nil else { throw Failure("\(String(describing: browser.problem))") }
        try await act("put back") { browser.undoManager?.undo() }
        await browser.lastMove?.value
        try await Task.sleep(for: .seconds(1))
        guard browser.selectedItems.count == some.count else { throw Failure("\(browser.selectedItems.count) came back.") }
        print("  memory: \(Self.memory)")
        try await act("close") { browser.close() }
        print("  memory without the scan: \(Self.memory)")
        Watchdog.note("the end")

        // That's on a slow virtual Mac.
        if let slowest = Watchdog.longestPauses.first, slowest.seconds > 3 { throw Failure("“\(slowest.activity)” is slow.") }
    }

    /// Makes as many files in one folder, and half as many in lots of folders.
    private static func makeCrowd(_ count: Int, in folder: URL) async throws {
        let path = folder.path(percentEncoded: false)
        let folders = count / 20
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<folders { mkdir("\(path)/Folder \(index)", 0o755) }
        let names: [@Sendable (Int) -> String] = [
            { "IMG_\($0).JPG" }, { "Screenshot \($0) at \($0 / 60 % 24).\($0 % 60).png" }, { "Ünïcödé \($0).txt" },
            { "\(UInt64($0) &* 0x9E37_79B9_7F4A_7C15).cache" }, { "message-\($0)@example.com.eml" },
        ]
        let failures = await inBackground {
            let failures = Atomic<Int>(0)
            DispatchQueue.concurrentPerform(iterations: count * 3 / 2) { index in
                let name = names[index % names.count](index)
                let place = index < count ? path : "\(path)/Folder \(index % folders)"
                let file = open("\(place)/\(name)", O_CREAT | O_WRONLY | O_TRUNC, 0o644)
                guard file >= 0 else {
                    failures.add(1, ordering: .relaxed)
                    return
                }
                _ = write(file, [UInt8(ascii: "a")], 1)
                close(file)
            }
            return failures.load(ordering: .relaxed)
        }
        if failures > 0 { throw Failure("\(failures) files couldn’t be made.") }
    }
}
#endif
