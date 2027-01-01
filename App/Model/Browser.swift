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
        /// Set if it's a whole volume and not a folder.
        var volume: Volume?

        init(url: URL) {
            self.url = url
            name = url.lastPathComponent
        }

        init(volume: Volume) {
            url = volume.url
            name = volume.name
            self.volume = volume
        }

        /// Asks the disk for what the URL alone doesn't tell, which can take a while.
        mutating func lookUp() {
            volume = Volume(url: url)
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

    private(set) var selection: NodeID?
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

    // What the window's sheets and panels show.
    var previewURL: URL?
    var trashCandidate: TrashCandidate?
    var problem: Problem?

    @ObservationIgnored weak var undoManager: UndoManager?
    /// Knows how much space deleting an item would free, as far as that was needed since the scan.
    @ObservationIgnored private(set) var reclaimableSpace = ReclaimableSpace()
    @ObservationIgnored var trashTask: Task<Void, Never>?
    @ObservationIgnored var lastMove: Task<Void, Never>?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var statisticsTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    // MARK: Scanning

    func open(_ volume: Volume) { open(Target(volume: volume)) }

    /// Scans a folder or volume and shows it in this window.
    func open(_ url: URL) { open(Target(url: url)) }

    /// Scans the first folder among some things that were dropped on the window.
    func open(firstFolderIn urls: [URL]) {
        Task {
            if let folder = await inBackground({ urls.first(where: \.isFolder) }) {
                open(folder)
            } else if let url = urls.first {
                problem = Problem(
                    title: "“\(url.lastPathComponent)” isn’t a folder",
                    message: "Drop a folder or disk on the window to see what’s in it.")
            }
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

    /// Scans everything again. What's on screen stays there until the new scan is done.
    func rescan() {
        guard canRescan else { return }
        startScan { [self] result in
            guard let tree else { return }
            let displayedPath = tree.pathBytes(of: displayed)
            let selectedPath = selection.map(tree.pathBytes)
            issues = result.issues
            scanDuration = result.duration
            replaceTree(with: result.tree)
            displayed = self.tree?.node(atPath: displayedPath) ?? .root
            select(selectedPath.flatMap { self.tree?.node(atPath: $0) })
            updateStatistics()
        }
    }

    /// Scans one folder again and leaves the rest as it is.
    func rescan(_ id: NodeID) {
        guard let tree, canRescan else { return }
        if id == .root { return rescan() }
        let path = tree.path(of: id)
        startScan(of: path) { [self] result in
            // The folder may have been moved to the Trash in the meantime.
            guard let tree = self.tree, tree.node(atPath: path) == id else { return }
            let displayedPath = tree.pathBytes(of: displayed)
            let selectedPath = selection.map(tree.pathBytes)
            self.tree?.replaceContents(of: id, with: result.tree)
            issues.removeAll { $0.path == path || $0.path.hasPrefix(path + "/") }
            issues += result.issues
            // Items inside the folder have new identifiers now.
            scanRevision += 1
            displayed = self.tree?.node(atPath: displayedPath) ?? id
            (past, future) = ([], [])
            treeWasEdited()
            select(selectedPath.flatMap { self.tree?.node(atPath: $0) })
        }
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
                if isFirst { target.lookUp() }
                return (DiskScanner(path: path), target)
            }
            guard !Task.isCancelled else { return }
            self.target = target
            if isFirst, target.volume == nil { RecentFolders.add(target.url) }
            do {
                // Ends together with the scan, and as soon as someone stops it.
                async let _ = follow(scanner, showsPreviews: isFirst)
                var result = try await scanner.run()
                var volume = target.volume
                if let before = volume {
                    (result, volume) = await inBackground { [result] in
                        // How much is free may have changed. Noting that in the tree makes a copy of it.
                        var result = result
                        let now = Volume(url: before.url) ?? before
                        if folder == nil { result.tree.setSpace(of: now) }
                        return (result, now)
                    }
                }
                guard !Task.isCancelled else { return }
                isScanning = false
                self.target?.volume = volume
                completion(result)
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

    // MARK: The tree

    private func replaceTree(with newTree: FileTree?, isPreview: Bool = false) {
        tree = newTree
        self.isPreview = isPreview
        scanRevision += 1
        // None of this means anything in the new tree.
        reclaimableSpace = ReclaimableSpace()
        displayed = .root
        (past, future) = ([], [])
        selection = nil
        hover.item = nil
        trashCandidate = nil
        (usage, largestFiles, matches) = ([], [], nil)
        if case .kind = highlight { highlight = nil }
        treeChanged()
    }

    private func treeWasEdited() {
        if let volume = target?.volume { tree?.setSpace(of: volume) }
        treeChanged()
    }

    private func treeChanged() {
        revision += 1
        updateStatistics()
        updateSearch()
    }

    /// Takes an item out of the tree after it was moved to the Trash. Returns what `returnToTree` needs to undo that.
    func removeFromTree(path: [UInt8]) -> NodeID? {
        guard let id = tree?.node(atPath: path), tree?.remove(id) == true, let tree else { return nil }
        if tree.isInside(displayed, id) { displayed = tree.parent(of: id) ?? .root }
        past.removeAll { tree.isInside($0, id) }
        future.removeAll { tree.isInside($0, id) }
        if let selection, tree.isInside(selection, id) { self.selection = nil }
        hover.item = nil
        treeWasEdited()
        return id
    }

    func returnToTree(_ id: NodeID) {
        tree?.restore(id)
        treeWasEdited()
        select(id)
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

    /// Selects an item. If it's somewhere else, the map zooms out just far enough to show it.
    func select(_ id: NodeID?) {
        guard !isPreview, let tree else { return }
        if selection != id { selection = id }
        guard let id else { return }
        // An open Quick Look panel follows the selection, like in Finder.
        if previewURL != nil, !tree[id].flags.contains(.synthetic) { previewURL = tree.url(of: id) }
        if !tree.isInside(id, displayed), let common = tree.ancestors(of: displayed).last(where: { tree.isInside(id, $0) }) {
            display(common)
        }
    }

    func selectParent() {
        if let tree, let selection, let parent = tree.parent(of: selection) { select(parent) }
    }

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

extension FileTree {
    /// Whatever is used but wasn't found belongs to other volumes on the same disk, to snapshots, or to folders that
    /// can't be read.
    fileprivate mutating func setSpace(of volume: Volume) {
        setVolumeSpace(free: volume.free, other: volume.capacity - volume.free - self[.root].allocated)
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
