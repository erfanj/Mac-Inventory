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
        /// Whether it's a folder that a server shares, which looks like a disk.
        var isOnServer = false
        /// When it was scanned. Nil until that's done for the first time.
        var date: Date?

        var isStartupDisk: Bool { url.filePath == "/" }

        init(url: URL) {
            self.url = url
            name = url.lastPathComponent
        }

        init(volume: Volume) {
            url = volume.url
            name = volume.name
            space = volume.space
            isOnServer = volume.isOnServer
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
            isOnServer = volume?.isOnServer == true
            name = volume?.name ?? FileManager.default.displayName(atPath: url.filePath)
        }
    }

    /// An earlier scan, and what has changed since then.
    struct Comparison {
        /// When the earlier scan was made.
        let date: Date
        fileprivate(set) var changes: TreeComparison
        /// Whether `changes` is about the tree as it is now. Working that out can take a moment.
        fileprivate(set) var isUpToDate = false

        fileprivate init(with earlier: FileTree, from date: Date) {
            self.date = date
            changes = TreeComparison(waitingFor: earlier)
        }
    }

    struct Problem: Equatable {
        let title: String
        let message: String
        /// The path of a folder that has changed since the scan. Scanning it again would help.
        var outdatedFolder: [UInt8]?
        /// Whether Full Disk Access would help.
        var needsFullDiskAccess = false
        /// What people can take care of in Finder.
        var filesForFinder: [URL] = []
    }

    private(set) var target: Target?
    /// Whether something is about to be shown. A disk can take a while to tell what it is.
    private var isOpening = false
    /// Whether there's nothing in this window, and nothing is about to be.
    var isFree: Bool { target == nil && !isOpening }

    /// Everything that was found. Nil until there is something to show.
    private(set) var tree: FileTree?
    /// Goes up whenever `tree` changes, so that views can tell without comparing trees.
    private(set) var revision = 0
    /// Goes up whenever items get new identifiers.
    private(set) var scanRevision = 0
    /// Goes up whenever this is about another tree. Until then, no identifier ever gets another meaning.
    private(set) var treeRevision = 0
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

    /// An earlier scan that this one is being compared with.
    private(set) var comparison: Comparison?
    /// Goes up whenever `coloring` changes.
    private(set) var colorRevision = 0

    var highlight: Highlight? {
        didSet { if highlight != oldValue { updateStatistics() } }
    }
    /// Files that it doesn't pick are dimmed, and don't count.
    var filter = FileFilter() {
        didSet { if filter != oldValue { updateFilter() } }
    }
    /// What the filter picks. Nil if it lets everything through.
    private(set) var picked: NodeSet?
    var searchText = "" {
        didSet { if searchText != oldValue { updateSearch() } }
    }
    private(set) var matches: SearchMatches?
    /// Goes up whenever `picked` or `matches` change.
    private(set) var focusRevision = 0
    /// Goes up whenever the cursor should move to the search field.
    private(set) var findRequests = 0

    /// What the displayed folder consists of. Nil until that's known.
    private(set) var legend: Legend?
    /// The largest files in the displayed folder. Only includes those that are highlighted, if something is.
    private(set) var largestFiles: [NodeID] = []
    /// What someone can probably do without, anywhere in the scan. Nil until that's known.
    private(set) var suggestions: [Suggestion]?

    var options = ViewOptions.saved {
        didSet {
            guard options != oldValue else { return }
            options.save()
            if options.metric != oldValue.metric { updateSuggestions() }
            if options.metric != oldValue.metric || options.opensPackages != oldValue.opensPackages {
                updateFilter()
            } else if options.coloring != oldValue.coloring {
                colorsHaveChanged()
            }
        }
    }

    /// What the colours of the map stand for.
    var coloring: TreemapColoring {
        if let comparison { return .change(comparison.changes) }
        return switch options.coloring {
        case .kind: .kind
        case .modified: .age(at: scanTime)
        }
    }

    /// The moment from which the age of files is seen. Otherwise nothing in an old scan would be new.
    private var scanTime: UInt32 { (target?.date ?? .now).treeSeconds }

    /// Files that are being written, if that takes a while. The last one was started last.
    private(set) var filesInProgress: [UnfinishedFile] = []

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
    /// What went wrong. People should know about it even if they have closed the window in the meantime.
    var problem: Problem? {
        didSet { if !hasWindow { problem?.show() } }
    }
    @ObservationIgnored var hasWindow = true

    @ObservationIgnored weak var undoManager: UndoManager?
    /// Knows how much space deleting an item would free, as far as that was needed since the scan.
    @ObservationIgnored private(set) var reclaimableSpace = ReclaimableSpace()
    @ObservationIgnored var trashTask: Task<Void, Never>?
    @ObservationIgnored var lastMove: Task<Void, Never>?
    /// How many times something was moved to the Trash or back.
    @ObservationIgnored var finishedMoves = 0
    /// What has come back from the Trash and isn't in the tree yet. Only another scan can find it.
    @ObservationIgnored var missedPaths: [[UInt8]] = []
    /// When something had last happened in the Trash when this last looked into it.
    @ObservationIgnored private var trashDate: Date?
    /// Whether this has moved something since then.
    @ObservationIgnored private var hasUsedTrash = false
    @ObservationIgnored private(set) var trashCheck: Task<Void, Never>?
    /// Whether someone has asked for another look while one was going on.
    @ObservationIgnored private var needsTrashCheck = false
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var comparisonTask: Task<Void, Never>?
    @ObservationIgnored private var filterTask: Task<Void, Never>?
    @ObservationIgnored private var statisticsTask: Task<Void, Never>?
    @ObservationIgnored private var suggestionsTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    // MARK: Scanning

    func open(_ volume: Volume) { open(Target(volume: volume)) }

    /// Scans a folder or volume and shows it in this window.
    func open(_ url: URL) { open(Target(url: url)) }

    /// Shows a folder or a saved scan. If there are several, for example because someone has dropped all of them on the
    /// window, each of the others gets a window of its own.
    func open(anyOf urls: [URL]) {
        openTask?.cancel()
        isOpening = true
        openTask = Task {
            let places = await inBackground { Place.all(in: urls) }
            guard !Task.isCancelled else { return }
            FinderService.openWindows(for: places.dropFirst().compactMap(\.url))
            switch places.first {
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
            // Something else may be about to be opened by now.
            if !Task.isCancelled { isOpening = false }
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
    ///
    /// - Parameter isComparing: Whether to show then what has changed since the scan that's on screen now.
    func rescan(isComparing: Bool = false) {
        guard canRescan else { return }
        let date = target?.date
        startScan { [self] result in
            guard let old = tree else { return }
            let view = viewState
            if isComparing, let date { comparison = Comparison(with: old, from: date) }
            issues = result.issues
            scanDuration = result.duration
            replaceTree(with: result.tree)
            restore(view, from: old)
            if isComparing { Inspector.show(.legend) }
        }
    }

    /// Scans one folder again and leaves the rest as it is.
    func rescan(_ id: NodeID) {
        guard let tree, canRescan else { return }
        // A new folder doesn't belong into an old scan.
        if id == .root || tree.isSaved { return rescan() }
        let path = tree.path(of: id)
        startScan(of: id) { [self] result in
            // The folder may have been moved to the Trash in the meantime.
            guard var tree = self.tree, let id = tree.node(atPath: path) else { return }
            tree.replaceContents(of: id, with: result.tree)
            replaceIssues(in: path, with: result.issues)
            showChanges(in: tree)
        }
    }

    private func replaceIssues(in folder: String, with new: [ScanIssue]) {
        issues.removeAll { $0.path == folder || $0.path.hasPrefix(folder + "/") }
        issues += new
    }

    /// Goes on with a newer version of the tree, in which some items are gone or have new identifiers.
    private func showChanges(in newTree: FileTree) {
        guard let old = tree else { return }
        let view = viewState
        if newTree.hasManyLeftovers {
            // This gives new identifiers to everything, like another scan of everything does.
            replaceTree(with: newTree.tidied())
        } else {
            tree = newTree
            scanRevision += 1
            forgetMissingItems()
        }
        restore(view, from: old)
        treeWasEdited()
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

    /// Scans the folder around some paths again, as soon as no other scan is going on.
    func rescan(aroundPaths paths: [[UInt8]]) {
        missedPaths += paths
        guard canRescan, let folder = tree?.folder(aroundPaths: missedPaths) else { return }
        missedPaths = []
        rescan(folder)
    }

    var canRescan: Bool { tree != nil && !isScanning }

    /// Stops a running scan. If nothing was shown before it started, this goes back to the start screen.
    func stopScanning() {
        scanTask?.cancel()
        scanTask = nil
        missedPaths = []
        isScanning = false
        if isPreview || tree == nil { close() }
        checkTrash()
    }

    /// Goes back to the start screen.
    func close() {
        openTask?.cancel()
        isOpening = false
        scanTask?.cancel()
        scanTask = nil
        missedPaths = []
        trashCheck?.cancel()
        trashCheck = nil
        isScanning = false
        target = nil
        issues = []
        scanDuration = nil
        searchText = ""
        highlight = nil
        filter = FileFilter()
        comparison = nil
        previewURL = nil
        replaceTree(with: nil)
    }

    /// - Parameters:
    ///   - id: A folder to scan. Nil stands for everything.
    ///   - isFirst: Whether there's nothing in the window yet. Then it shows the largest items while the scan goes on.
    private func startScan(
        of id: NodeID? = nil, isFirst: Bool = false, completion: @escaping @MainActor (ScanResult) -> Void
    ) {
        guard let target else { return }
        let part = id.flatMap { id in tree.map { (id: id, tree: $0) } }
        let folder = part.map { $0.tree.path(of: $0.id) }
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
            let (scanner, target, trash) = await inBackground {
                var target = target
                if looksUpTarget { target.lookUp() }
                let leftOut = ScanSettings.leftOutFolders
                let scanner =
                    part.map { DiskScanner($0.id, of: $0.tree, leavingOut: leftOut) }
                    ?? DiskScanner(path: path, leavingOut: leftOut)
                return (scanner, target, folder == nil ? TrashFolder(for: target.url) : nil)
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
                if folder == nil {
                    newTarget.date = .now
                    trashDate = trash?.date
                }
                self.target = newTarget
                completion(result)
                if looksUpTarget, newTarget.space == nil { RecentPlaces.add(newTarget.url) }
                // Nobody knows whether the scan got there before or after that.
                rescan(aroundPaths: finishedMoves == movesBefore ? [] : [Array((path + "/").utf8)])
                checkTrash()
            } catch {
                let problem = await Self.problem(
                    with: error, for: folder.map { ($0 as NSString).lastPathComponent } ?? target.name)
                guard !Task.isCancelled else { return }
                isScanning = false
                // If the folder was moved to the Trash in the meantime, there's nothing to say about it.
                if folder.map({ tree?.node(atPath: $0) != nil }) ?? true { self.problem = problem }
                if isPreview || tree == nil { close() }
                rescan(aroundPaths: [])
                checkTrash()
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

    /// Says why a scan failed.
    private static func problem(with error: any Error, for name: String) async -> Problem {
        let title = "“\(name)” couldn’t be scanned"
        let reason: String
        switch error {
        case ScanError.cannotOpen(_, EPERM):
            // That's how macOS keeps apps from what's private, such as the backups of Time Machine. It's the same for other
            // disks and for folders like Documents, if people have said no when it asked them.
            if await inBackground({ !FullDiskAccess.isGranted }) {
                return Problem(
                    title: title,
                    message: "macOS protects it. Mac Inventory can read it if you allow Full Disk Access, and then scan "
                        + "again.",
                    needsFullDiskAccess: true)
            }
            reason = "macOS keeps it from all other apps, even from those with Full Disk Access."
        case ScanError.cannotOpen(_, ENOENT): reason = "It may have been moved, renamed, deleted or ejected."
        case ScanError.cannotOpen(_, EACCES): reason = "You don’t have permission to read it."
        case ScanError.cannotOpen(_, let number): reason = String(cString: strerror(number)) + "."
        case ScanError.tooManyItems: reason = "It contains more items than Mac Inventory can handle."
        default: reason = error.localizedDescription
        }
        return Problem(title: title, message: reason)
    }

    // MARK: Writing files

    /// Runs some work that makes a file, and tells people if it takes a while or doesn't succeed.
    func write(to url: URL, _ work: @escaping @Sendable () throws -> Void) {
        let file = UnfinishedFile(name: url.lastPathComponent)
        file.task = Task {
            // Ends together with the work.
            async let _ = announce(file)
            let result = await inBackground { Result(catching: work) }
            guard !Task.isCancelled else { return }
            filesInProgress.removeAll { $0 === file }
            switch result {
            case .success: file.errand.end()
            case .failure(let error):
                problem = Problem(title: "“\(file.name)” couldn’t be saved", message: error.localizedDescription)
                file.errand.end(hasFailed: true)
            }
        }
    }

    private func announce(_ file: UnfinishedFile) async {
        try? await Task.sleep(for: .milliseconds(500))
        if !Task.isCancelled { filesInProgress.append(file) }
    }

    /// Nothing is left of a file that isn't complete.
    func stopWriting(_ file: UnfinishedFile) {
        file.task?.cancel()
        filesInProgress.removeAll { $0 === file }
        // Even if the disk doesn't answer any more, nothing keeps the app from quitting now.
        file.errand.end()
    }

    // MARK: The tree

    private func replaceTree(with newTree: FileTree?, isPreview: Bool = false) {
        tree = newTree
        self.isPreview = isPreview
        scanRevision += 1
        treeRevision += 1
        // None of this means anything in the new tree.
        reclaimableSpace = ReclaimableSpace()
        displayed = .root
        (past, future) = ([], [])
        (selectedItems, selectedGroup, collected) = ([], nil, ItemGroup())
        hover.item = nil
        trashCandidate = nil
        (legend, largestFiles, picked, matches, suggestions) = (nil, [], nil, nil, nil)
        if case .kind = highlight { highlight = nil }
        if let old = comparison { comparison = Comparison(with: old.changes.earlier, from: old.date) }
        treeChanged()
        colorsHaveChanged()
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
        updateComparison()
        updateFilter()
        updateSuggestions()
    }

    /// Takes items out of the tree after they were moved to the Trash.
    func removeFromTree(_ items: [NodeID]) {
        guard let removed = tree?.remove(items), !removed.isEmpty, let tree else { return }
        displayed = (tree.ancestors(of: displayed) + [displayed]).last(where: tree.contains) ?? .root
        selectedItems.removeAll { !tree.contains($0) }
        forgetMissingItems()
        treeWasEdited()
    }

    func returnToTree(_ items: [NodeID]) {
        tree?.restore(items)
        treeWasEdited()
        // Someone can have put back the folder around them in Finder, and this doesn't know about it yet.
        select(items.filter { tree?.contains($0) == true })
    }

    private func forgetMissingItems() {
        guard let tree else { return }
        past.removeAll { !tree.contains($0) }
        future.removeAll { !tree.contains($0) }
        if let item = hover.item, !tree.contains(item.node) { hover.item = nil }
    }

    /// Brings everything up to date if something has happened in the Trash. People also throw things away in Finder, and
    /// that's where they empty the Trash or put something back.
    ///
    /// - Parameter isChanged: Whether something was moved just now. Otherwise, the date of the Trash tells.
    func checkTrash(isChanged: Bool = false) {
        if isChanged { hasUsedTrash = true }
        // One look at a time. If the disk doesn't answer, it doesn't help to ask again and again.
        guard trashCheck == nil else { return needsTrashCheck = true }
        // At the end of a scan, this is called again.
        guard let target, let tree, !isPreview, !isScanning, !tree.isSaved else { return }
        needsTrashCheck = false
        trashCheck = Task {
            let isDone = await lookIntoTrash(of: target)
            // There may be something else in this window by now.
            guard !Task.isCancelled else { return }
            trashCheck = nil
            if !isDone || needsTrashCheck { checkTrash() }
        }
    }

    /// Does the same, and waits until it's done.
    func followTrash() async {
        checkTrash()
        while let check = trashCheck, !check.isCancelled { await check.value }
    }

    /// Returns false if something else has happened in the meantime, so that this has to be done once more.
    private func lookIntoTrash(of target: Target) async -> Bool {
        let trash = await inBackground { TrashFolder(for: target.url) }
        guard !Task.isCancelled, !isScanning, let tree else { return false }
        let (revision, isChanged) = (revision, hasUsedTrash)
        guard isChanged || trash?.date != trashDate else { return true }
        var changes: TrashChanges?
        if let trash { changes = await .find(in: tree, trash: trash.path, leavingOut: ScanSettings.leftOutFolders) }
        let (newTree, space) = await inBackground { [changes] in
            var newTree = changes?.tree ?? tree
            let space = target.space == nil ? nil : Volume(url: target.url)?.space
            if let space { newTree.setSpace(space) }
            return (newTree, space)
        }
        guard !Task.isCancelled, revision == self.revision else { return false }
        trashDate = trash?.date
        hasUsedTrash = hasUsedTrash && needsTrashCheck
        let hasOtherSpace = space != nil && space != self.target?.space
        if hasOtherSpace { self.target?.space = space }
        if let changes, !changes.isEmpty {
            for (folder, result) in changes.scans { replaceIssues(in: tree.path(of: folder), with: result.issues) }
            // If someone has emptied the Trash, other files may be the last ones that have some data.
            if !isChanged { reclaimableSpace = ReclaimableSpace() }
            showChanges(in: newTree)
        } else if hasOtherSpace {
            self.tree = newTree
            treeWasEdited()
        }
        return true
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

    /// Selects some items, and zooms out as far as it takes to show all of them.
    func reveal(_ ids: [NodeID]) {
        guard !isPreview, let tree else { return }
        let folder = (tree.ancestors(of: displayed) + [displayed]).last { folder in
            ids.allSatisfy { $0 != folder && tree.isInside($0, folder) }
        }
        if let folder { display(folder) }
        select(ids)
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
        Inspector.show()
    }

    func removeFromCollected(_ ids: [NodeID]) {
        let ids = Set(ids)
        if let tree { collected = ItemGroup(collected.items.filter { !ids.contains($0) }, in: tree) }
    }

    func emptyCollected() { collected = ItemGroup() }

    // MARK: Comparing

    /// Shows what has changed since a scan that was saved before this one.
    func compare(with file: URL) {
        guard let tree, canSave, let date = target?.date else { return }
        let (name, revision) = (file.lastPathComponent, revision)
        openTask?.cancel()
        isOpening = false
        openTask = Task {
            let result = await inBackground {
                Result {
                    let scan = try SavedScan(contentsOf: file)
                    return (scan, TreeComparison(of: tree, with: scan.tree))
                }
            }
            guard !Task.isCancelled else { return }
            switch result {
            case .failure(let error):
                problem = Problem(title: "“\(name)” couldn’t be opened", message: error.localizedDescription)
            // A saved scan only knows the second.
            case .success((let scan, _)) where scan.details.date.timeIntervalSince(date) > 1:
                problem = Problem(
                    title: "“\(name)” is newer than this scan",
                    message: "Open it first, and then compare it with the earlier one.")
            case .success((let scan, nil)):
                problem = Problem(
                    title: "“\(name)” can’t be compared with this scan",
                    message: "It’s about “\(scan.tree.rootPath)”, and this one is about “\(tree.rootPath)”.")
            case .success((let scan, let changes?)):
                comparison = Comparison(with: scan.tree, from: scan.details.date)
                // Something may have been moved to the Trash meanwhile, for example.
                if revision == self.revision {
                    comparison?.changes = changes
                    comparison?.isUpToDate = true
                } else {
                    updateComparison()
                }
                colorsHaveChanged()
                Inspector.show(.legend)
                // This is the same scan. Only a new one can tell what has changed since then.
                if !tree.isSaved, abs(scan.details.date.timeIntervalSince(date)) < 1 { rescan() }
            }
        }
    }

    func stopComparing() {
        comparisonTask?.cancel()
        comparison = nil
        colorsHaveChanged()
    }

    private func updateComparison() {
        comparisonTask?.cancel()
        guard let tree, !isPreview, let earlier = comparison?.changes.earlier else { return }
        // What's known so far is still right for most items, so it stays there until then.
        comparison?.isUpToDate = false
        comparisonTask = Task {
            let changes = await inBackground { TreeComparison(of: tree, with: earlier) }
            guard !Task.isCancelled else { return }
            guard let changes else { return stopComparing() }
            comparison?.changes = changes
            comparison?.isUpToDate = true
            colorsHaveChanged()
        }
    }

    /// Shows the space on the disk that isn't in any file.
    func selectOtherSpace() {
        guard let tree, let id = tree.syntheticNodes.first(where: { !tree.kind(of: $0).isFreeSpace }) else { return }
        options.showsOtherSpace = true
        select(id)
    }

    // MARK: Colours

    /// Lets the files of one colour stand out, or all of them if that's how it is already.
    func toggleHighlight(_ new: Highlight) {
        // For a moment, a list can still be about what the colours stood for before.
        guard coloring.fits(new) else { return }
        highlight = highlight == new ? nil : new
    }

    /// Has to be called when the colours stand for something else than before.
    private func colorsHaveChanged() {
        colorRevision += 1
        if let highlight, !coloring.fits(highlight) { self.highlight = nil }
        updateStatistics()
    }

    // MARK: Summaries

    /// Finds out what the filter picks, and then everything that depends on that.
    private func updateFilter() {
        filterTask?.cancel()
        guard let tree, !isPreview, !filter.isEmpty else {
            picked = nil
            focusRevision += 1
            updateStatistics()
            return updateSearch()
        }
        let (filter, options, now) = (filter, options, scanTime)
        filterTask = Task {
            let picked = await inBackground {
                tree.items(pickedBy: filter, metric: options.metric, opensPackages: options.opensPackages, at: now)
            }
            guard !Task.isCancelled else { return }
            self.picked = picked
            focusRevision += 1
            updateStatistics()
            updateSearch()
        }
    }

    private func updateStatistics() {
        statisticsTask?.cancel()
        guard let tree, !isPreview else { return }
        // It happens again when the comparison is done. Until then, the numbers would be wrong.
        if let comparison, !comparison.isUpToDate { return }
        let request = LegendRequest(
            tree: tree, folder: displayed, metric: options.metric, opensPackages: options.opensPackages,
            coloring: coloring, earlierDate: comparison?.date, highlight: highlight, filter: filter, picked: picked,
            now: scanTime)
        statisticsTask = Task {
            let (legend, largestFiles) = await inBackground { (request.legend(), request.largestFiles()) }
            guard !Task.isCancelled else { return }
            self.legend = legend
            self.largestFiles = largestFiles
        }
    }

    private func updateSuggestions() {
        suggestionsTask?.cancel()
        guard let tree, !isPreview else { return }
        let (metric, now) = (options.metric, scanTime)
        suggestionsTask = Task {
            let suggestions = await inBackground {
                tree.suggestions(home: ScanSettings.homeFolder, metric: metric, at: now)
            }
            if !Task.isCancelled { self.suggestions = suggestions }
        }
    }

    func find() { findRequests += 1 }

    /// Whether the search field has text in it that can be looked for.
    var isSearching: Bool { !isPreview && !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    private func updateSearch() {
        searchTask?.cancel()
        guard let tree, isSearching else {
            if matches != nil { focusRevision += 1 }
            matches = nil
            return
        }
        let (text, metric, picked) = (searchText.trimmingCharacters(in: .whitespaces), options.metric, picked)
        searchTask = Task {
            // Waits for a moment, in case another letter follows.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let matches = await inBackground {
                tree.search(for: text, in: .root, limit: 500, metric: metric) { picked?.contains($0) ?? true }
            }
            guard !Task.isCancelled else { return }
            self.matches = matches
            focusRevision += 1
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
