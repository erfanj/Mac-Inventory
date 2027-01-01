import AppKit
import InventoryCore
import Observation

/// Everything one window shows: a scan, and what the person is looking at in it.
@MainActor @Observable
final class Browser {
    /// What was scanned.
    struct Target: Equatable {
        let url: URL
        var name: String
        /// How much room the disk has. Nil if it's a folder and not a whole disk.
        var space: Volume.Space?
        /// When it was scanned. Nil until that's done for the first time.
        var date: Date?

        init(url: URL) {
            self.url = url
            name = url.lastPathComponent
        }

        init(volume: Volume) {
            url = volume.url
            name = volume.name
            space = volume.space
        }

        init(_ scan: SavedScan) {
            url = URL(filePath: scan.tree.rootPath, directoryHint: .isDirectory)
            name = scan.details.name
            space = scan.details.space
            date = scan.details.date
        }

        /// Asks the disk for what the URL alone doesn't tell, which can take a while.
        mutating func lookUp() {
            let volume = Volume(url: url)
            space = volume?.space
            name = volume?.name ?? FileManager.default.displayName(atPath: url.filePath)
        }
    }

    struct Problem: Equatable {
        let title: String
        let message: String
        /// The path of a folder that has changed since the scan. Scanning it again would help.
        var outdatedFolder: [UInt8]?
        /// Whether Full Disk Access would help.
        var needsFullDiskAccess = false
    }

    private(set) var target: Target?

    /// Everything that was found. Nil until there is something to show.
    private(set) var tree: FileTree?
    /// Goes up whenever `tree` changes, so that views can tell without comparing trees.
    private(set) var revision = 0
    /// Goes up whenever items get new identifiers.
    private(set) var scanRevision = 0
    /// Whether `tree` only holds the largest items that a running scan has found so far. Items get new
    /// identifiers in every preview, so they can't be selected.
    private(set) var isPreview = false

    private(set) var isScanning = false {
        didSet { if isScanning != oldValue { updateShowsProgress() } }
    }
    /// Whether a scan has been running for a moment. Most folders are done before anyone could read how far it is.
    private(set) var showsProgress = false
    private(set) var progress = ScanProgress()
    private(set) var issues: [ScanIssue] = []
    private(set) var scanDuration: Duration?

    /// The folder that fills the map.
    private(set) var displayed = NodeID.root
    private var past: [NodeID] = []
    private var future: [NodeID] = []

    /// The selected items, in the order in which they were selected.
    private(set) var selectedItems: [NodeID] = []
    /// The item that was selected last. If there are several, this is the one that the map follows.
    var selection: NodeID? { selectedItems.last }
    /// The selected items as a whole, if there are several.
    private(set) var selectedGroup: ItemGroup?
    /// Items that someone has put aside, to move them to the Trash together.
    private(set) var collected = ItemGroup()
    let hover = HoverState()

    var highlight: Highlight? {
        didSet { if highlight != oldValue { updateStatistics() } }
    }
    var searchText = "" {
        didSet { if searchText != oldValue { updateSearch() } }
    }
    private(set) var matches: SearchMatches?
    /// Goes up whenever `matches` changes.
    private(set) var searchRevision = 0
    /// Goes up whenever the cursor should move to the search field.
    private(set) var findRequests = 0

    /// What the displayed folder consists of.
    private(set) var usage: [CategoryUsage] = []
    /// The largest files in the displayed folder. Only includes files of the highlighted kind, if there is one.
    private(set) var largestFiles: [NodeID] = []

    var options = ViewOptions.saved {
        didSet {
            guard options != oldValue else { return }
            options.save()
            updateStatistics()
            if options.metric != oldValue.metric { updateSearch() }
        }
    }

    /// The name of a file that's being written, if that takes a while.
    private(set) var fileInProgress: String?

    // What the window's sheets and panels show.
    var previewURL: URL?
    /// Everything that the Quick Look panel can go through.
    var previewURLs: [URL] {
        guard let previewURL else { return [] }
        guard let tree, 2...1000 ~= selectedItems.count else { return [previewURL] }
        let urls = selectedItems.filter { !tree[$0].flags.contains(.synthetic) }.map(tree.url(of:))
        return urls.contains(previewURL) ? urls : [previewURL]
    }
    var trashCandidate: TrashCandidate?
    var problem: Problem?

    @ObservationIgnored weak var undoManager: UndoManager?
    /// Knows how much space deleting an item would free, as far as that was needed since the scan.
    @ObservationIgnored private(set) var reclaimableSpace = ReclaimableSpace()
    @ObservationIgnored var trashTask: Task<Void, Never>?
    @ObservationIgnored var lastMove: Task<Void, Never>?
    /// How many times something was moved to the Trash or back.
    @ObservationIgnored var finishedMoves = 0
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var writeTask: Task<Void, Never>?
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var statisticsTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    // MARK: Scanning

    func open(_ volume: Volume) { open(Target(volume: volume)) }

    /// Scans a folder or volume and shows it in this window.
    func open(_ url: URL) { open(Target(url: url)) }

    /// Shows the first folder or saved scan among some things, for example those that were dropped on the window.
    func open(anyOf urls: [URL]) {
        openTask?.cancel()
        openTask = Task {
            let place = await inBackground { Place(anyOf: urls) }
            guard !Task.isCancelled else { return }
            switch place {
            case .folder(let url): open(url)
            case .savedScan(let url): await openSavedScan(url)
            case .other(let name):
                problem = Problem(
                    title: "“\(name)” can’t be opened",
                    message: "Mac Inventory shows what’s in folders, disks and the scans that it has saved.")
            case .missing(let name):
                problem = Problem(
                    title: "“\(name)” isn’t there", message: "It may have been moved, renamed or deleted.")
            case nil: break
            }
        }
    }

    private func openSavedScan(_ file: URL) async {
        let result = await inBackground { Result { try SavedScan(contentsOf: file) } }
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let scan):
            close()
            target = Target(scan)
            issues = scan.details.issues
            replaceTree(with: scan.tree)
            RecentPlaces.add(file)
        case .failure(let error):
            problem = Problem(
                title: "“\(file.lastPathComponent)” couldn’t be opened", message: error.localizedDescription)
        }
    }

    private func open(_ target: Target) {
        close()
        self.target = target
        startScan(isFirst: true) { [self] result in
            issues = result.issues
            scanDuration = result.duration
            replaceTree(with: result.tree)
        }
    }

    /// Whether this shows how things were some time ago, and not what's there now.
    var isSavedScan: Bool { tree?.isSaved == true }

    /// Scans everything again. What's on screen stays there until the new scan is done.
    func rescan() {
        guard canRescan else { return }
        startScan { [self] result in
            guard let old = tree else { return }
            let view = viewState
            issues = result.issues
            scanDuration = result.duration
            replaceTree(with: result.tree)
            restore(view, from: old)
        }
    }

    /// Scans one folder again and leaves the rest as it is.
    func rescan(_ id: NodeID) {
        guard let tree, canRescan else { return }
        // A new folder doesn't belong into an old scan.
        if id == .root || tree.isSaved { return rescan() }
        let path = tree.path(of: id)
        startScan(of: path) { [self] result in
            // The folder may have been moved to the Trash in the meantime.
            guard let old = self.tree, old.node(atPath: path) == id else { return }
            let view = viewState
            self.tree?.replaceContents(of: id, with: result.tree)
            issues.removeAll { $0.path == path || $0.path.hasPrefix(path + "/") }
            issues += result.issues
            // Items inside the folder have new identifiers now.
            scanRevision += 1
            (past, future) = ([], [])
            restore(view, from: old)
            treeWasEdited()
        }
    }

    /// What should still be there after another scan, if the items are.
    private typealias ViewState = (displayed: NodeID, selected: [NodeID], collected: [NodeID])

    private var viewState: ViewState { (displayed, selectedItems, collected.items) }

    private func restore(_ view: ViewState, from old: FileTree) {
        guard let tree else { return }
        // If the displayed folder is gone, the one around it is the next best.
        let folders = tree.counterparts(of: old.ancestors(of: view.displayed) + [view.displayed], from: old)
        displayed = folders.compactMap(\.self).last ?? .root
        collected = ItemGroup(tree.counterparts(of: view.collected, from: old).compactMap(\.self), in: tree)
        select(tree.counterparts(of: view.selected, from: old).compactMap(\.self))
        updateStatistics()
    }

    func rescanFolder(atPath path: [UInt8]) {
        if let id = tree?.node(atPath: path) { rescan(id) }
    }

    var canRescan: Bool { tree != nil && !isScanning }

    /// Stops a running scan. If nothing was shown before it started, this goes back to the start screen.
    func stopScanning() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        if isPreview || tree == nil { close() }
    }

    /// Goes back to the start screen.
    func close() {
        openTask?.cancel()
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        target = nil
        issues = []
        scanDuration = nil
        searchText = ""
        highlight = nil
        previewURL = nil
        replaceTree(with: nil)
    }

    /// - Parameters:
    ///   - folder: The path of a folder to scan. Nil stands for everything.
    ///   - isFirst: Whether there's nothing in the window yet. Then it shows the largest items while the scan goes on.
    private func startScan(
        of folder: String? = nil, isFirst: Bool = false, completion: @escaping @MainActor (ScanResult) -> Void
    ) {
        guard let target else { return }
        let path = folder ?? target.url.filePath
        // All that's known about a saved scan is how it was.
        let looksUpTarget = isFirst || isSavedScan
        let movesBefore = finishedMoves
        progress = ScanProgress()
        isScanning = true
        scanTask = Task {
            // Without this, macOS slows the scan down as soon as other windows cover this app's.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Scanning")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            // Even this can take a while, if the disk is asleep or on a server.
            let (scanner, target) = await inBackground {
                var target = target
                if looksUpTarget { target.lookUp() }
                return (DiskScanner(path: path), target)
            }
            guard !Task.isCancelled else { return }
            if isFirst { self.target = target }
            do {
                // Ends together with the scan, and as soon as someone stops it.
                async let _ = follow(scanner, showsPreviews: isFirst)
                var result = try await scanner.run()
                var newTarget = target
                if let before = target.space {
                    (result, newTarget.space) = await inBackground { [result] in
                        // How much is free may have changed. Noting that in the tree makes a copy of it.
                        var result = result
                        let now = Volume(url: target.url)?.space ?? before
                        if folder == nil { result.tree.setSpace(now) }
                        return (result, now)
                    }
                }
                guard !Task.isCancelled else { return }
                isScanning = false
                if folder == nil { newTarget.date = .now }
                self.target = newTarget
                completion(result)
                if looksUpTarget, newTarget.space == nil { RecentPlaces.add(newTarget.url) }
                // Nobody knows whether the scan got there before or after that.
                if finishedMoves != movesBefore { rescan(folder.flatMap { tree?.node(atPath: $0) } ?? .root) }
            } catch {
                guard !Task.isCancelled else { return }
                isScanning = false
                report(error, for: folder.map { ($0 as NSString).lastPathComponent } ?? target.name)
                if isPreview || tree == nil { close() }
            }
        }
    }

    /// Shows how far a scan is, a few times per second.
    private func follow(_ scanner: DiskScanner, showsPreviews: Bool) async {
        while !Task.isCancelled {
            let (preview, progress) = await inBackground {
                (showsPreviews ? scanner.preview() : nil, scanner.progress)
            }
            guard !Task.isCancelled else { return }
            self.progress = progress
            if let preview, preview[.root].allocated > 0 { replaceTree(with: preview, isPreview: true) }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    private func updateShowsProgress() {
        progressTask?.cancel()
        showsProgress = false
        guard isScanning else { return }
        progressTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { showsProgress = true }
        }
    }

    private func report(_ error: any Error, for name: String) {
        let reason =
            switch error {
            case ScanError.cannotOpen(_, let number): String(cString: strerror(number)) + "."
            case ScanError.tooManyItems: "It contains more items than Mac Inventory can handle."
            default: error.localizedDescription
            }
        problem = Problem(title: "“\(name)” couldn’t be scanned", message: reason)
    }

    // MARK: Writing files

    /// Runs some work that makes a file, and tells people if it takes a while or doesn't succeed.
    func write(to url: URL, _ work: @escaping @Sendable () throws -> Void) {
        stopWriting()
        let name = url.lastPathComponent
        writeTask = Task {
            // Ends together with the work.
            async let _ = announce(name)
            let result = await inBackground { Result(catching: work) }
            guard !Task.isCancelled else { return }
            fileInProgress = nil
            if case .failure(let error) = result {
                problem = Problem(title: "“\(name)” couldn’t be saved", message: error.localizedDescription)
            }
        }
    }

    private func announce(_ name: String) async {
        try? await Task.sleep(for: .milliseconds(500))
        if !Task.isCancelled { fileInProgress = name }
    }

    /// Nothing is left of a file that isn't complete.
    func stopWriting() {
        writeTask?.cancel()
        fileInProgress = nil
    }

    // MARK: The tree

    private func replaceTree(with newTree: FileTree?, isPreview: Bool = false) {
        tree = newTree
        self.isPreview = isPreview
        scanRevision += 1
        // None of this means anything in the new tree.
        reclaimableSpace = ReclaimableSpace()
        displayed = .root
        (past, future) = ([], [])
        (selectedItems, selectedGroup, collected) = ([], nil, ItemGroup())
        hover.item = nil
        trashCandidate = nil
        (usage, largestFiles, matches) = ([], [], nil)
        if case .kind = highlight { highlight = nil }
        treeChanged()
    }

    private func treeWasEdited() {
        if let space = target?.space { tree?.setSpace(space) }
        // Sizes may have changed, and some items may be gone.
        updateSelectedGroup()
        if let tree { collected = ItemGroup(collected.items, in: tree) }
        treeChanged()
    }

    private func treeChanged() {
        revision += 1
        updateStatistics()
        updateSearch()
    }

    /// Takes items out of the tree after they were moved to the Trash.
    func removeFromTree(_ items: [NodeID]) {
        guard let removed = tree?.remove(items), !removed.isEmpty, let tree else { return }
        let gone = Set(removed)
        func isGone(_ id: NodeID) -> Bool { gone.contains(id) || tree.ancestors(of: id).contains(where: gone.contains) }
        let path = tree.ancestors(of: displayed) + [displayed]
        if let first = path.firstIndex(where: gone.contains) { displayed = path[max(first - 1, 0)] }
        past.removeAll(where: isGone)
        future.removeAll(where: isGone)
        selectedItems.removeAll(where: isGone)
        hover.item = nil
        treeWasEdited()
    }

    func returnToTree(_ items: [NodeID]) {
        tree?.restore(items)
        treeWasEdited()
        select(items)
    }

    // MARK: Navigation

    /// Shows a folder in the map.
    func display(_ id: NodeID) {
        guard let tree, !isPreview, id != displayed, tree.isExpandable(id, opensPackages: true) else { return }
        past.append(displayed)
        future = []
        show(id)
    }

    var canGoBack: Bool { !past.isEmpty }
    var canGoForward: Bool { !future.isEmpty }

    func goBack() {
        guard let previous = past.popLast() else { return }
        future.append(displayed)
        show(previous)
    }

    func goForward() {
        guard let next = future.popLast() else { return }
        past.append(displayed)
        show(next)
    }

    private func show(_ id: NodeID) {
        displayed = id
        hover.item = nil
        updateStatistics()
    }

    var canZoomOut: Bool { displayed != .root }

    func zoomOut() {
        if let parent = tree?.parent(of: displayed) { display(parent) }
    }

    /// The next folder on the way from the displayed folder to the selected item.
    var zoomInTarget: NodeID? {
        guard let tree, let selection, selection != displayed, tree.isInside(selection, displayed) else { return nil }
        let path = tree.ancestors(of: selection) + [selection]
        guard let position = path.firstIndex(of: displayed) else { return nil }
        let next = path[position + 1]
        return tree.isExpandable(next, opensPackages: true) ? next : nil
    }

    func zoomIn() {
        if let zoomInTarget { display(zoomInTarget) }
    }

    // MARK: Selecting

    /// Selects one item, or nothing.
    func select(_ id: NodeID?) { select(id.map { [$0] } ?? []) }

    /// Selects some items. If the last one is somewhere else, the map zooms out just far enough to show it.
    func select(_ ids: [NodeID]) {
        guard !isPreview, let tree else { return }
        if selectedItems != ids {
            selectedItems = ids
            updateSelectedGroup()
        }
        guard let id = ids.last else { return }
        // An open Quick Look panel follows the selection, like in Finder.
        if previewURL != nil, !tree[id].flags.contains(.synthetic) { previewURL = tree.url(of: id) }
        guard !tree.isInside(id, displayed) else { return }
        if let common = tree.ancestors(of: displayed).last(where: { tree.isInside(id, $0) }) { display(common) }
    }

    /// Selects what a list says. Those that were selected before keep their order.
    func select(_ ids: Set<NodeID>, inOrderOf list: [NodeID]) {
        let before = Set(selectedItems)
        select(selectedItems.filter(ids.contains) + list.filter { ids.contains($0) && !before.contains($0) })
    }

    /// Adds an item to those that are selected, or takes it out if it's one of them.
    func toggleSelection(of id: NodeID) {
        let others = selectedItems.filter { $0 != id }
        select(others.count < selectedItems.count ? others : others + [id])
    }

    func selectParent() {
        if let tree, let selection, let parent = tree.parent(of: selection) { select(parent) }
    }

    private func updateSelectedGroup() {
        let group = selectedItems.count > 1 ? tree.map { ItemGroup(selectedItems, in: $0) } : nil
        if selectedGroup != group { selectedGroup = group }
    }

    // MARK: Collecting

    /// Whether an item has been put aside, alone or with a folder around it.
    func isCollected(_ id: NodeID) -> Bool {
        guard let tree, !collected.isEmpty else { return false }
        return collected.contains(id) || tree.ancestors(of: id).contains(where: collected.contains)
    }

    func collect(_ ids: [NodeID]) {
        if let tree { collected = ItemGroup(collected.items + ids, in: tree) }
        // That's where they go. Otherwise it would look as if nothing had happened.
        UserDefaults.standard.set(true, forKey: "showsInspector")
    }

    func removeFromCollected(_ ids: [NodeID]) {
        let ids = Set(ids)
        if let tree { collected = ItemGroup(collected.items.filter { !ids.contains($0) }, in: tree) }
    }

    func emptyCollected() { collected = ItemGroup() }

    // MARK: Summaries

    private func updateStatistics() {
        statisticsTask?.cancel()
        guard let tree, !isPreview else { return }
        let (folder, options, highlight) = (displayed, options, highlight)
        statisticsTask = Task {
            let (usage, largestFiles) = await inBackground {
                (
                    tree.usage(in: folder, metric: options.metric, opensPackages: options.opensPackages),
                    tree.largestFiles(
                        in: folder, limit: 200, metric: options.metric, opensPackages: options.opensPackages
                    ) { highlight?.includes($0) ?? true }
                )
            }
            guard !Task.isCancelled else { return }
            self.usage = usage
            self.largestFiles = largestFiles
        }
    }

    func find() { findRequests += 1 }

    /// Whether the search field has text in it that can be looked for.
    var isSearching: Bool { !isPreview && !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    private func updateSearch() {
        searchTask?.cancel()
        guard let tree, isSearching else {
            matches = nil
            searchRevision += 1
            return
        }
        let (text, metric) = (searchText.trimmingCharacters(in: .whitespaces), options.metric)
        searchTask = Task {
            // Waits for a moment, in case another letter follows.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let matches = await inBackground { tree.search(for: text, in: .root, limit: 500, metric: metric) }
            guard !Task.isCancelled else { return }
            self.matches = matches
            searchRevision += 1
        }
    }
}

/// What's under the pointer. It's separate from the browser because it changes all the time, and only the few
/// views that show it should have to update.
@MainActor @Observable
final class HoverState {
    struct Item: Equatable {
        /// The item, or for a group of small items, the folder that contains them.
        var node: NodeID
        /// Set for a group of items that are too small to be shown one by one.
        var smallItems: Int?
        var bytes: Int64
    }

    var item: Item?
}
