import InventoryCore
import SwiftUI

/// All folders and files, as a list that can be expanded.
///
/// This is an AppKit view, because a folder can have a hundred thousand files in it.
struct FileOutline: View {
    let browser: Browser

    var body: some View {
        if let tree = browser.tree {
            Representable(
                browser: browser,
                content: Content(
                    tree: tree, revision: browser.revision, scanRevision: browser.scanRevision,
                    treeRevision: browser.treeRevision, isPreview: browser.isPreview, displayed: browser.displayed,
                    selection: browser.selectedItems,
                    options: browser.options, coloring: browser.coloring, colorRevision: browser.colorRevision),
                isHidden: browser.isSearching)
        } else {
            Color.clear
        }
    }

    fileprivate struct Content {
        var tree: FileTree
        var revision: Int
        var scanRevision: Int
        var treeRevision: Int
        var isPreview: Bool
        var displayed: NodeID
        var selection: [NodeID]
        var options: ViewOptions
        var coloring: TreemapColoring
        var colorRevision: Int

        /// Whether there are the same rows with the same things in them as in another state.
        func hasSameRows(as other: Content) -> Bool {
            revision == other.revision && scanRevision == other.scanRevision && hasSameOrder(as: other)
        }

        /// Whether the same items would be in the same order as in another state.
        func hasSameOrder(as other: Content) -> Bool {
            options == other.options && colorRevision == other.colorRevision
        }

        func sortedChildren(of folder: NodeID, byName names: inout NameOrder) -> [NodeID] {
            let children = tree.children(of: folder).filter { id in
                guard tree[id].flags.contains(.synthetic) else { return true }
                return tree.kind(of: id).isFreeSpace ? options.showsFreeSpace : options.showsOtherSpace
            }
            switch options.order {
            case .size:
                // What has changed most comes first, if that's what the list shows.
                return children.map { id in
                    let change = coloring.difference(of: id, in: tree, metric: options.metric) ?? 0
                    return (id: id, change: abs(change), size: tree[id].size(options.metric))
                }
                .sorted { ($0.change, $0.size) > ($1.change, $1.size) }
                .map(\.id)
            case .modified: return children.sorted { tree[$0].modified > tree[$1].modified }
            case .name: return names.sorted(children, in: folder, of: tree)
            }
        }
    }

    private struct Representable: NSViewRepresentable {
        let browser: Browser
        let content: Content
        let isHidden: Bool

        func makeCoordinator() -> OutlineController { OutlineController(browser: browser) }

        func makeNSView(context: Context) -> NSScrollView {
            let scrollView = NSScrollView()
            scrollView.documentView = context.coordinator.outline
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.drawsBackground = false
            scrollView.automaticallyAdjustsContentInsets = true
            return scrollView
        }

        func updateNSView(_ view: NSScrollView, context: Context) {
            context.coordinator.show(content)
            // Otherwise the Tab key could move the focus into a list that nobody can see.
            view.isHidden = isHidden
        }
    }
}

@MainActor
private final class OutlineController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    /// The outline view tells items apart by object identity, so there's one object for each item.
    private final class Item: NSObject {
        let id: NodeID
        var children: [Item]?

        init(_ id: NodeID) { self.id = id }
    }

    let outline = OutlineView()
    private let browser: Browser
    private var content: FileOutline.Content?
    private var root = Item(.root)
    private var items: [NodeID: Item] = [:]
    private var names = NameOrder()
    /// What's inside a closed package isn't listed. If it's selected, the row of the package is, and stands for it.
    private var standIns: [NodeID: [NodeID]] = [:]
    private var isUpdating = false

    init(browser: Browser) {
        self.browser = browser
        super.init()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.allowsMultipleSelection = true
        outline.headerView = nil
        outline.style = .sourceList
        outline.backgroundColor = .clear
        outline.rowHeight = FileCell.height
        outline.indentationPerLevel = 13
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(selectClickedItem)
        outline.doubleAction = #selector(openClickedItem)
        outline.setAccessibilityIdentifier("files")
        outline.setAccessibilityLabel("Files")
        outline.menuForRow = { [weak self] row in self?.menu(forRow: row) }
        outline.pressSpace = { browser.perform(.quickLook, on: browser.selectedItems) }
    }

    private func item(atRow row: Int) -> Item? { row < 0 ? nil : outline.item(atRow: row) as? Item }

    // MARK: Updating

    func show(_ new: FileOutline.Content) {
        let old = content
        var needsReveal = old?.selection != new.selection
        // Someone can be somewhere else in the list. They only have to be led back if something has moved.
        let scrolls = needsReveal || old?.hasSameOrder(as: new) == false
        isUpdating = true
        defer { isUpdating = false }

        if let old, old.hasSameRows(as: new) {
            content = new
            if old.displayed != new.displayed {
                outline.enumerateAvailableRowViews { [self] rowView, row in
                    guard let cell = rowView.view(atColumn: 0) as? FileCell, let item = item(atRow: row) else { return }
                    cell.isDisplayed = item.id == new.displayed
                }
            }
        } else if let old, old.treeRevision == new.treeRevision {
            // Mostly the same items with other sizes, or in another order. Folders stay open, unless another scan of them has
            // given new identifiers to what's inside.
            let isPartlyNew = old.scanRevision != new.scanRevision
            let replaced = isPartlyNew ? openFolders(in: old).filter { !new.tree.hasPlace(for: $0) } : []
            let folders = new.tree.counterparts(of: replaced, from: old.tree)
            content = new
            if isPartlyNew { items = items.filter { new.tree.hasPlace(for: $0.key) } }
            root.children = nil
            for item in items.values { item.children = nil }
            outline.reloadData()
            expand(folders)
            needsReveal = true
        } else {
            let folders = old.map { new.tree.counterparts(of: openFolders(in: $0), from: $0.tree) } ?? []
            // Until the folders are open again, the list can be so short that it scrolls up.
            let position = outline.enclosingScrollView?.contentView.bounds.origin
            content = new
            root = Item(.root)
            (items, names) = ([:], NameOrder())
            outline.reloadData()
            expand(folders)
            if old != nil, let position { scroll(to: position) }
            needsReveal = true
        }
        if needsReveal { reveal(new.selection, scrolls: scrolls) }
    }

    /// The folders around each of them have to come first, so that they're open by then.
    private func expand(_ folders: [NodeID?]) {
        outline.update {
            for case let folder? in folders { if let item = item(for: folder) { outline.expandItem(item) } }
        }
    }

    private func scroll(to position: CGPoint) {
        guard let scrollView = outline.enclosingScrollView, scrollView.contentView.bounds.origin != position else { return }
        let clipView = scrollView.contentView
        clipView.scroll(to: clipView.constrainBoundsRect(CGRect(origin: position, size: clipView.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    /// Outermost folders come first.
    private func openFolders(in content: FileOutline.Content) -> [NodeID] {
        guard !content.isPreview else { return [] }
        return (0..<outline.numberOfRows).compactMap { row in
            item(atRow: row).flatMap { outline.isItemExpanded($0) ? $0.id : nil }
        }
    }

    /// Expands a folder, and every folder around it. This ends at a closed package, because what's inside isn't listed.
    /// Returns that package.
    private func open(_ id: NodeID) -> NodeID? {
        guard let content else { return nil }
        for folder in (content.tree.ancestors(of: id) + [id]).dropFirst() {
            guard content.tree.isExpandable(folder, opensPackages: content.options.opensPackages) else { return folder }
            if let item = item(for: folder) { outline.expandItem(item) }
        }
        return nil
    }

    /// Selects the rows of some items.
    ///
    /// - Parameter scrolls: Whether it also makes sure that the last one can be seen.
    private func reveal(_ ids: [NodeID], scrolls: Bool) {
        guard let tree = content?.tree else { return }
        standIns = [:]
        // A lot of them can be in the same folder, so there's only one look at each folder.
        var (folders, packages): (Set<NodeID>, [NodeID: NodeID]) = ([], [:])
        var listed: [Item] = []
        outline.update {
            for id in ids {
                guard let folder = tree.parent(of: id) else { continue }
                if folders.insert(folder).inserted { packages[folder] = open(folder) }
                let package = packages[folder]
                if let package { standIns[package, default: []].append(id) }
                if let item = item(for: package ?? id) { listed.append(item) }
            }
        }
        // Rows move while folders are being opened, so this has to wait until all of them are.
        let rows = rows(of: listed)
        let selection = IndexSet(rows.sorted())
        if outline.selectedRowIndexes != selection { outline.selectRowIndexes(selection, byExtendingSelection: false) }
        if scrolls, let last = rows.last { outline.scrollRowToVisible(last) }
    }

    /// The rows of some items, without those that aren't listed.
    private func rows(of items: [Item]) -> [Int] {
        // To find one of them, the outline view may have to go through all rows. It shouldn't do that thousands of times.
        if items.count < 20 { return items.map { outline.row(forItem: $0) }.filter { $0 >= 0 } }
        var rows: [Item: Int] = [:]
        for row in 0..<outline.numberOfRows { if let item = item(atRow: row) { rows[item] = row } }
        return items.compactMap { rows[$0] }
    }

    // MARK: Items

    /// The object for an item. Nil if it isn't in the list, for example because it's inside a closed package.
    private func item(for id: NodeID) -> Item? {
        if let item = items[id] { return item }
        guard let parent = content?.tree.parent(of: id) else { return id == .root ? root : nil }
        if let parent = item(for: parent) { _ = children(of: parent) }
        return items[id]
    }

    private func children(of item: Item) -> [Item] {
        if let children = item.children { return children }
        guard let content else { return [] }
        let children = content.sortedChildren(of: item.id, byName: &names).map { id in
            let child = items[id] ?? Item(id)
            items[id] = child
            return child
        }
        item.children = children
        return children
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        children(of: item as? Item ?? root).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        children(of: item as? Item ?? root)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let content, !content.isPreview, let item = item as? Item else { return false }
        return content.tree.isExpandable(item.id, opensPackages: content.options.opensPackages)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let content, let id = (item as? Item)?.id else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("file")
        let cell = outlineView.makeView(withIdentifier: identifier, owner: nil) as? FileCell ?? FileCell()
        cell.identifier = identifier
        cell.show(id, in: content, scale: outline.window?.backingScaleFactor ?? 2)
        cell.isDisplayed = id == content.displayed
        return cell
    }

    func outlineView(
        _ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any
    ) -> String? {
        (item as? Item).flatMap { content?.tree.name(of: $0.id) }
    }

    // MARK: Actions

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { content?.isPreview == false }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating, content?.scanRevision == browser.scanRevision else { return }
        let before = Set(browser.selectedItems)
        let ids = outline.selectedRowIndexes.compactMap { item(atRow: $0)?.id }.flatMap { id in
            let inside = standIns[id, default: []].filter(before.contains)
            return inside.isEmpty ? [id] : inside
        }
        browser.select(Set(ids), inOrderOf: ids)
        // The right rows are selected already.
        content?.selection = browser.selectedItems
    }

    /// A click on a row that stands for something inside means the row itself. For the outline view, nothing changes then.
    @objc private func selectClickedItem() {
        guard let id = item(atRow: outline.clickedRow)?.id, standIns[id] != nil else { return }
        if NSEvent.modifierFlags.isForOneItem { browser.select(id) }
    }

    @objc private func openClickedItem() {
        guard let id = item(atRow: outline.clickedRow)?.id else { return }
        browser.perform(browser.isAvailable(.zoomIn, for: [id]) ? .zoomIn : .quickLook, on: [id])
    }

    /// The menu is for all selected items if the row is one of them, and only for the row otherwise.
    private func menu(forRow row: Int) -> NSMenu? {
        guard let id = item(atRow: row)?.id else { return nil }
        if !browser.selectedItems.contains(id) {
            browser.select(id)
            outline.selectRowIndexes([row], byExtendingSelection: false)
        }
        return NSHostingMenu(rootView: ItemMenu(browser: browser, items: browser.selectedItems))
    }
}

extension NSEvent.ModifierFlags {
    /// Whether a click selects only what was clicked, and not one more.
    var isForOneItem: Bool { isDisjoint(with: [.command, .shift]) }
}

private final class OutlineView: NSOutlineView {
    var menuForRow: ((Int) -> NSMenu?)?
    var pressSpace: (() -> Void)?

    /// Opens or closes many folders at once. Otherwise, the rows on screen would be brought up to date after each of them,
    /// which takes minutes for thousands of folders.
    func update(_ changes: () -> Void) {
        beginUpdates()
        changes()
        endUpdates()
    }

    // With the Option key, people open or close everything inside as well.

    override func expandItem(_ item: Any?, expandChildren: Bool) {
        guard expandChildren else { return super.expandItem(item, expandChildren: false) }
        update { super.expandItem(item, expandChildren: true) }
    }

    override func collapseItem(_ item: Any?, collapseChildren: Bool) {
        guard collapseChildren else { return super.collapseItem(item, collapseChildren: false) }
        update { super.collapseItem(item, collapseChildren: true) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        return row < 0 ? nil : menuForRow?(row)
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " { pressSpace?() } else { super.keyDown(with: event) }
    }
}

/// Keeps small text readable in the sidebar of macOS 27, like `DetailStyle`. Other versions of macOS need the blending for
/// that, at least in dark mode.
private final class DetailLabel: NSTextField {
    override var allowsVibrancy: Bool {
        if #available(macOS 27, *) { return false }
        return super.allowsVibrancy
    }
}

/// One line of the list: an icon, a name and a size. The bar below shows how much of the folder around it the item
/// takes up.
private final class FileCell: NSTableCellView {
    static let height: CGFloat = 30

    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let size = DetailLabel(labelWithString: "")
    private let bar = NSView()
    private var share: CGFloat = 0
    private var barColors: (light: SRGBColor, dark: SRGBColor)?
    private var iconSources: [FileIcons.Source] = []
    /// How many pixels a point has.
    private var scale: CGFloat = 2
    private var loading: Task<Void, Never>?

    /// Whether the map currently shows this folder.
    var isDisplayed = false {
        didSet { name.font = .systemFont(ofSize: 13, weight: isDisplayed ? .semibold : .regular) }
    }

    init() {
        super.init(frame: .zero)
        name.lineBreakMode = .byTruncatingMiddle
        name.cell?.truncatesLastVisibleLine = true
        // Like in Finder, a name that's cut off appears in full when the pointer rests on it.
        name.allowsExpansionToolTips = true
        size.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        size.textColor = .secondaryLabelColor
        size.alignment = .right
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 1.5
        for view in [icon, name, size, bar] { addSubview(view) }
        imageView = icon
        textField = name
        // VoiceOver would only say that there's an image. It doesn't ask the view about that, but the cell in it.
        icon.cell?.setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func show(_ id: NodeID, in content: FileOutline.Content, scale: CGFloat) {
        let (tree, metric, coloring) = (content.tree, content.options.metric, content.coloring)
        let node = tree[id]
        let bytes = node.size(metric)
        let sources = FileIcons.sources(for: id, in: tree)
        if sources != iconSources { icon.image = nil }
        iconSources = sources
        self.scale = scale
        showIcon()
        name.stringValue = tree.name(of: id)
        size.stringValue = tree.reasonForUnknownSize(of: id) ?? coloring.amount(of: id, in: tree, metric: metric)
        let whole = tree.parent(of: id).map { tree[$0].size(metric) } ?? 0
        share = whole > 0 ? min(CGFloat(bytes) / CGFloat(whole), 1) : 0
        barColors = (
            coloring.color(of: id, in: tree, metric: metric, dark: false),
            coloring.color(of: id, in: tree, metric: metric, dark: true)
        )
        // There can be files of any kind in a folder. They're grey on the map, too.
        if case .kind = coloring, node.isDirectory, !node.flags.contains(.package) { barColors = nil }
        needsLayout = true
        needsDisplay = true
    }

    private func showIcon() {
        let look = FileIcons.Look(size: 18, scale: scale, isDark: isDark)
        let (image, missing) = FileIcons.best(of: iconSources, look: look)
        // Until there's one for another display or for dark mode, the old one is better than none.
        if let image { icon.image = image }
        loading?.cancel()
        guard !missing.isEmpty else { return }
        loading = Task { [weak self] in
            for source in missing {
                guard let image = await FileIcons.load(source, look: look), !Task.isCancelled else { return }
                self?.icon.image = image
            }
        }
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        showIcon()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let window else { return }
        scale = window.backingScaleFactor
        showIcon()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let left: CGFloat = 24
        icon.frame = CGRect(x: 1, y: (bounds.height - 18) / 2, width: 18, height: 18)
        let sizeWidth = min(size.intrinsicContentSize.width, bounds.width / 2)
        let textHeight = name.intrinsicContentSize.height
        // Both stand on the same line. In the middle of a pixel, text would be blurred.
        let top = (4.5 * scale).rounded() / scale
        // Text fields draw their text a little inside their frame.
        size.frame = size.frame(
            forAlignmentRect: CGRect(x: bounds.width - sizeWidth, y: top, width: sizeWidth, height: textHeight))
        let nameWidth = max(0, bounds.width - left - sizeWidth - 10)
        name.frame = name.frame(forAlignmentRect: CGRect(x: left, y: 4, width: nameWidth, height: textHeight))
        bar.frame = CGRect(x: left, y: bounds.height - 7, width: max(2, (bounds.width - left) * share), height: 3)
    }

    override func updateLayer() {
        let color = barColors.map { NSColor(isDark ? $0.dark : $0.light) } ?? NSColor(white: 0.5, alpha: 0.45)
        bar.layer?.backgroundColor = color.cgColor
        bar.isHidden = share == 0
    }

    override var wantsUpdateLayer: Bool { true }
}

extension NSColor {
    convenience init(_ color: SRGBColor) {
        self.init(srgbRed: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue), alpha: 1)
    }
}
