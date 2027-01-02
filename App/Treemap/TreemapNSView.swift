import AppKit
import InventoryCore
import Metal
import OSLog
import QuartzCore
import SwiftUI

/// Draws a treemap and lets people explore it with the mouse, the trackpad and the keyboard.
///
/// Nothing is drawn unless something changes. When it does, every tile moves to its new place, driven by the
/// display's refresh rate.
final class TreemapNSView: NSView {
    struct Content {
        var tree: FileTree
        var revision: Int
        /// When all of it was scanned. Nil until that's done for the first time.
        var date: Date?
        var isPreview: Bool
        var root: NodeID
        var selection: [NodeID]
        var options: ViewOptions
        var coloring: TreemapColoring
        var colorRevision: Int
        var highlight: Highlight?
        var picked: NodeSet?
        var matches: SearchMatches?
        var focusRevision: Int

        /// Whether tiles are in the same places as in another state.
        func hasSameLayout(as other: Content) -> Bool {
            revision == other.revision && root == other.root && options.hasSameLayout(as: other.options)
        }

        /// Whether tiles look the same as in another state.
        func hasSameColors(as other: Content) -> Bool {
            colorRevision == other.colorRevision && highlight == other.highlight && focusRevision == other.focusRevision
        }
    }

    /// Shared by all windows, because setting it up takes a moment.
    static let renderer = MTLCreateSystemDefaultDevice().flatMap { try? TreemapRenderer(device: $0) }
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "", category: "map")

    private let browser: Browser
    private let canvas = LayerView()
    private let overlay = LayerView()
    /// Holds everything that's drawn on top of the tiles. In here, y goes down.
    private let board = CALayer()
    private let labels = TreemapLabels()
    private let selectionMarker = SelectionMarker()
    private let hoverMarker = HoverMarker()

    private var content: Content?
    private var picture: TreemapRenderer.Picture?
    private var scene: TreemapRenderer.Scene?
    private let buffers = TreemapNSView.renderer.map { TreemapBuffers(device: $0.device) }
    /// Frees the buffers once nothing has moved for a while.
    private var cleanup: Task<Void, Never>?
    private var transition: TreemapTransition?
    private var progress = 1.0
    /// Set during a transition. Its clock starts with the first frame.
    private var animation: (start: CFTimeInterval?, duration: CFTimeInterval)?
    /// Runs while more frames are needed.
    private var frameTimer: CADisplayLink?
    private var frameCount = 0
    private var magnification: CGFloat?
    private var accessibleTiles: [NSAccessibilityElement]?

    init(browser: Browser) {
        self.browser = browser
        super.init(frame: .zero)
        canvas.content.isOpaque = true
        overlay.content.masksToBounds = true
        overlay.content.addSublayer(board)
        for layer in [labels.layer, hoverMarker.layer, selectionMarker.layer] { board.addSublayer(layer) }
        for view in [canvas, overlay] {
            view.isHidden = true
            addSubview(view)
        }
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // This follows the view by itself. Replacing it after every layout, as views often do, has a risk: if the pointer
        // leaves at that moment, nobody gets to know.
        let options: NSTrackingArea.Options = [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("map")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    private var pixelSize: (width: Int, height: Int) {
        (Int((bounds.width * scale).rounded()), Int((bounds.height * scale).rounded()))
    }

    // MARK: Showing something

    func show(_ content: Content?) {
        let previous = self.content
        self.content = content
        defer {
            // Others see that the scan is done, or that the map goes into a folder.
            if let content, !content.isPreview, previous?.date != content.date || previous?.root != content.root {
                announce("\(accessibilityLabel() ?? ""), \(amount(of: content.root, in: content))")
            }
        }
        guard let content else {
            stopAnimation()
            (picture, scene, transition) = (nil, nil, nil)
            labels.removeAll()
            (canvas.isHidden, overlay.isHidden) = (true, true)
            // The pictures are large, and SwiftUI can keep views around after their window was closed.
            withoutImplicitAnimations { canvas.content.contents = nil }
            cleanup?.cancel()
            buffers?.removeAll()
            return
        }
        guard let previous, picture != nil else { return update(over: 0) }
        if !content.hasSameLayout(as: previous) {
            update(over: content.isPreview && previous.isPreview ? 0.3 : 0.45)
        } else if !content.hasSameColors(as: previous) {
            update(over: 0.2)
        } else if content.selection != previous.selection {
            withoutImplicitAnimations {
                chooseSelectedTiles()
                placeOverlay()
            }
        }
    }

    override func layout() {
        super.layout()
        canvas.frame = bounds
        overlay.frame = bounds
        withoutImplicitAnimations {
            board.frame = CGRect(origin: .zero, size: bounds.size)
            // Whether y already goes down depends on what AppKit did to the layers around this one.
            if !board.contentsAreFlipped() { board.isGeometryFlipped.toggle() }
        }
        let (width, height) = pixelSize
        if picture?.layout.width != width || picture?.layout.height != height { update(over: 0) }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        update(over: 0)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            if let window { NotificationCenter.default.removeObserver(self, name: name, object: window) }
            guard let newWindow else { continue }
            NotificationCenter.default.addObserver(self, selector: #selector(refreshHover), name: name, object: newWindow)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return stopAnimation() }
        needsLayout = true
        needsDisplay = true
        // The arrow keys should work without a click on the map first.
        window.initialFirstResponder = self
        Task { self.window?.makeFirstResponder(self) }
    }

    /// Lays out the current content and moves everything from where it is now to where it belongs.
    private func update(over duration: CFTimeInterval) {
        guard let content, let renderer = Self.renderer, window != nil else { return }
        let (width, height) = pixelSize
        guard width > 0, height > 0 else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua

        var options = TreemapLayout.Options()
        options.metric = content.options.metric
        options.opensPackages = content.options.opensPackages
        options.showsFreeSpace = content.options.showsFreeSpace
        options.showsOtherSpace = content.options.showsOtherSpace
        options.minimumTileArea = 12 * scale * scale
        options.folderGap = 3 * scale
        options.titleHeight = content.options.showsTitles ? TreemapLabels.titleHeight * scale : 0
        let layout = TreemapLayout(
            tree: content.tree, root: content.root, width: width, height: height, options: options)
        let colors = TreemapColors(
            content.coloring, for: layout, of: content.tree, metric: content.options.metric, dark: isDark)
        let new = TreemapRenderer.Picture(
            layout: layout, colors: colors, emphasis: emphasis(for: layout, colors, in: content))

        var old = duration > 0 ? picture ?? new : new
        if animation != nil, duration > 0, let transition {
            // Tiles that are still moving continue from where they are.
            old.layout = old.layout.stopped(at: Float(progress), of: transition)
        }
        let transition = TreemapTransition(from: old.layout, to: new.layout)
        scene = renderer.makeScene(transition, from: old, to: new, dark: isDark)
        picture = new
        self.transition = transition
        if accessibleTiles != nil {
            accessibleTiles = nil
            // VoiceOver keeps the old ones until it gets to know that there are others.
            NSAccessibility.post(element: self, notification: .layoutChanged)
        }
        if duration > 0, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            startAnimation(duration)
        } else {
            stopAnimation()
            needsDisplay = true
        }

        withoutImplicitAnimations {
            (canvas.isHidden, overlay.isHidden) = (false, false)
            let look = TreemapLabels.Look(
                isDark: isDark, hasMoreContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
            labels.update(
                from: old.layout, to: new, transition: transition, content: content, look: look, scale: scale)
            chooseSelectedTiles()
            hoverMarker.hide()
            placeOverlay()
        }
    }

    private func emphasis(for layout: TreemapLayout, _ colors: TreemapColors, in content: Content) -> [Float] {
        guard content.highlight != nil || content.picked != nil || content.matches != nil else { return [] }
        return layout.emphasis(
            of: content.tree, metric: content.options.metric, picked: content.picked, found: content.matches?.touched
        ) { cell in
            content.highlight?.includes(layout.cells[cell], in: colors.groups[cell]) ?? true
        }
    }

    private func withoutImplicitAnimations(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    // MARK: Drawing

    override var wantsUpdateLayer: Bool { true }

    /// Draws one frame. However much has changed, AppKit calls this only once before it updates the screen.
    override func updateLayer() {
        guard let renderer = Self.renderer, let scene, let layout = picture?.layout else { return }
        guard let texture = buffers?.next(width: layout.width, height: layout.height) else {
            // The labels wait as well, so that they stay in step with the tiles.
            Self.logger.debug("All buffers are in use, so the next frame has to wait")
            return startTimer()
        }
        renderer.draw(scene, progress: Float(progress), scale: Float(scale), into: texture)
        withoutImplicitAnimations {
            canvas.content.contents = texture.iosurface
            frameCount += 1
            placeOverlay()
            if animation == nil { finishTransition() }
        }
    }

    /// Moves what's on top of the tiles to where they are now.
    private func placeOverlay() {
        labels.place(at: progress)
        selectionMarker.place(at: progress)
    }

    private func startAnimation(_ duration: CFTimeInterval) {
        cleanup?.cancel()
        progress = 0
        animation = (nil, duration)
        startTimer()
    }

    private func stopAnimation() {
        progress = 1
        animation = nil
        stopTimer()
    }

    private func startTimer() {
        guard frameTimer == nil else { return }
        let timer = displayLink(target: self, selector: #selector(prepareNextFrame))
        timer.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        timer.add(to: .main, forMode: .common)
        frameTimer = timer
    }

    private func stopTimer() {
        frameTimer?.invalidate()
        frameTimer = nil
    }

    /// Called whenever the display is about to show something new.
    @objc private func prepareNextFrame(_ timer: CADisplayLink) {
        needsDisplay = true
        guard let animation else { return stopTimer() }
        // Getting here can take a while after a big change. Nothing of the transition should be skipped then.
        let start = animation.start ?? CACurrentMediaTime()
        self.animation?.start = start
        let time = min(max((timer.targetTimestamp - start) / animation.duration, 0), 1)
        progress = time * time * (3 - 2 * time)  // Slow at both ends.
        if time >= 1 { stopAnimation() }
    }

    private func finishTransition() {
        Self.logger.debug("The map is up to date after \(self.frameCount) frames")
        frameCount = 0
        labels.finishTransition()
        refreshHover()
        // On a large display, they take up hundreds of megabytes. What's on screen stays there without them.
        cleanup?.cancel()
        cleanup = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.buffers?.removeAll() }
        }
    }

    // MARK: Markers

    /// Where a cell is drawn, in points.
    private func frame(ofCell position: Int) -> (rect: CGRect, radius: CGFloat)? {
        guard let cells = picture?.layout.cells, cells.indices.contains(position) else { return nil }
        var rect = cells[position].rect
        rect.inset(by: cells[position].inset)
        return (CGRect(rect, scale: scale), CGFloat(cells[position].cornerRadius) / scale)
    }

    private func chooseSelectedTiles() {
        guard let content, let transition, let layout = picture?.layout else { return selectionMarker.show([]) }
        let cells = layout.cells(showing: content.selection, in: content.tree)
        // Without a limit, selecting everything in a huge folder would slow down every frame.
        let largest = cells.count <= 2000 ? cells : Array(
            cells.sorted { layout.cells[$0].rect.area > layout.cells[$1].rect.area }.prefix(2000))
        selectionMarker.show(
            largest.compactMap { cell in
                guard cell > 0, let (rect, radius) = frame(ofCell: cell) else { return nil }
                let start = transition.tiles[transition.staying.lowerBound + cell].from
                return SelectionMarker.Tile(
                    from: animation == nil ? rect : CGRect(start, scale: scale), to: rect, radius: radius)
            })
    }

    /// The identifiers on screen are only valid for the tree they came from.
    private var isUpToDate: Bool { content?.revision == browser.revision && content?.isPreview == false }

    /// Something else can be under the pointer although it hasn't moved. In a window in the background, nothing is.
    @objc private func refreshHover() {
        guard let window, window.isKeyWindow else { return updateHover(at: nil) }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        updateHover(at: bounds.contains(point) ? point : nil)
    }

    private func updateHover(at point: CGPoint?) {
        withoutImplicitAnimations {
            guard let point else {
                hoverMarker.hide()
                if browser.hover.item != nil { browser.hover.item = nil }
                return
            }
            // After a transition, this happens again.
            guard isUpToDate, animation == nil, let content, let layout = picture?.layout else { return }
            guard
                let position = layout.cell(atX: Float(point.x * scale), y: Float(point.y * scale)), position > 0,
                let (rect, radius) = frame(ofCell: position)
            else { return updateHover(at: nil) }
            let cell = layout.cells[position]
            if cell.role == .remainder {
                let items = layout.smallItems(at: position, in: content.tree)
                let bytes = items.reduce(0) { $0 + content.tree[$1].size(content.options.metric) }
                browser.hover.item = .init(node: cell.node, smallItems: items.count, bytes: bytes)
            } else {
                let bytes = content.tree[cell.node].size(content.options.metric)
                browser.hover.item = .init(node: cell.node, smallItems: nil, bytes: bytes)
            }
            hoverMarker.show(rect, radius: radius)
        }
    }

    // MARK: Mouse and trackpad

    private func cell(at event: NSEvent) -> Int? {
        guard isUpToDate else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        return picture?.layout.cell(atX: Float(point.x * scale), y: Float(point.y * scale))
    }

    override func mouseMoved(with event: NSEvent) { updateHover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { updateHover(at: nil) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let cell = cell(at: event), let node = picture?.layout.cells[cell].node else { return }
        if !event.modifierFlags.isForOneItem {
            if cell > 0 { browser.toggleSelection(of: node) }
        } else if event.clickCount == 1 {
            browser.select(cell == 0 ? nil : node)
        } else if event.clickCount == 2 {
            zoomIn(at: cell)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let cell = cell(at: event), cell > 0, let node = picture?.layout.cells[cell].node else { return nil }
        return menu(for: node)
    }

    /// The menu is for all selected items if this is one of them, and only for this one otherwise.
    private func menu(for node: NodeID) -> NSMenu {
        if !browser.selectedItems.contains(node) { browser.select(node) }
        return NSHostingMenu(rootView: ItemMenu(browser: browser, items: browser.selectedItems))
    }

    override func magnify(with event: NSEvent) {
        // One pinch zooms by one step.
        if event.phase == .began { magnification = 0 }
        guard let total = magnification.map({ $0 + event.magnification }) else { return }
        magnification = total
        if total > 0.2 {
            magnification = nil
            if let cell = cell(at: event) { zoomIn(at: cell) }
        } else if total < -0.2 {
            magnification = nil
            browser.zoomOut()
        }
    }

    override func smartMagnify(with event: NSEvent) {
        if let cell = cell(at: event), cell > 0 { zoomIn(at: cell) } else { browser.zoomOut() }
    }

    /// Shows the innermost folder around a cell that people can recognize as a group, because it has a title or a
    /// gap around it.
    private func zoomIn(at position: Int) {
        guard position > 0, let cells = picture?.layout.cells else { return }
        let folder = cells[...position].indices.last { index in
            index > 0 && cells[index].role == .folder && Int(cells[index].end) > position
                && (cells[index].titleHeight > 0 || cells[index].depth == 1 || index == position)
        }
        // A closed package, or a folder that's too small to show what's in it, has no group around its contents.
        browser.display(cells[folder ?? position].node)
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " {
            browser.perform(.quickLook, on: browser.selectedItems)
        } else {
            interpretKeyEvents([event])
        }
    }

    /// ⌘= does the same as ⌘+, because on many keyboards, + needs the Shift key.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard modifiers == .command, event.charactersIgnoringModifiers == "=" else {
            return super.performKeyEquivalent(with: event)
        }
        browser.zoomIn()
        return true
    }

    override func moveLeft(_ sender: Any?) { moveSelection(dx: -1, dy: 0) }
    override func moveRight(_ sender: Any?) { moveSelection(dx: 1, dy: 0) }
    override func moveUp(_ sender: Any?) { moveSelection(dx: 0, dy: -1) }
    override func moveDown(_ sender: Any?) { moveSelection(dx: 0, dy: 1) }
    override func moveLeftAndModifySelection(_ sender: Any?) { moveSelection(dx: -1, dy: 0, isExtending: true) }
    override func moveRightAndModifySelection(_ sender: Any?) { moveSelection(dx: 1, dy: 0, isExtending: true) }
    override func moveUpAndModifySelection(_ sender: Any?) { moveSelection(dx: 0, dy: -1, isExtending: true) }
    override func moveDownAndModifySelection(_ sender: Any?) { moveSelection(dx: 0, dy: 1, isExtending: true) }
    override func insertNewline(_ sender: Any?) { browser.zoomIn() }
    override func insertTab(_ sender: Any?) { window?.selectNextKeyView(sender) }
    override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(sender) }

    override func cancelOperation(_ sender: Any?) {
        if browser.showsProgress {
            browser.stopScanning()
        } else if browser.highlight != nil {
            browser.highlight = nil
        } else if browser.selection != nil {
            browser.select(nil)
        } else {
            browser.zoomOut()
        }
    }

    /// Selects the tile next to the one that was selected last, alone or together with the others.
    private func moveSelection(dx: Float, dy: Float, isExtending: Bool = false) {
        guard isUpToDate, let content, let layout = picture?.layout else { return }
        func select(_ node: NodeID, with others: [NodeID] = []) {
            browser.select(others.filter { $0 != node } + [node])
            announce("\(content.tree.name(of: node)), \(amount(of: node, in: content))")
        }
        let current = browser.selection.flatMap { layout.cell(showing: $0, in: content.tree) } ?? 0
        guard current > 0 else {
            if let first = layout.cells.first(where: { $0.role == .item }) { select(first.node) }
            return
        }
        let rect = layout.cells[current].rect
        // Starts just outside the tile, and skips the gaps and titles of folders on the way.
        var x = dx == 0 ? (rect.minX + rect.maxX) / 2 : dx < 0 ? rect.minX - 1 : rect.maxX + 1
        var y = dy == 0 ? (rect.minY + rect.maxY) / 2 : dy < 0 ? rect.minY - 1 : rect.maxY + 1
        while let next = layout.cell(atX: x, y: y) {
            if layout.cells[next].role == .item {
                return select(layout.cells[next].node, with: isExtending ? browser.selectedItems : [])
            }
            x += dx * 2
            y += dy * 2
        }
    }

    // MARK: Accessibility

    override func accessibilityLabel() -> String? {
        content.map { "Map of \($0.tree.name(of: $0.root))" } ?? "Map"
    }

    private func amount(of node: NodeID, in content: Content) -> String {
        content.coloring.amount(of: node, in: content.tree, metric: content.options.metric)
    }

    /// Lets VoiceOver say what everyone else can see.
    private func announce(_ text: String) {
        guard let window, window.isKeyWindow else { return }
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// The largest things on the map, as elements that can be read out and selected.
    override func accessibilityChildren() -> [Any]? {
        guard let content, !content.isPreview, let cells = picture?.layout.cells else { return [] }
        if let accessibleTiles { return accessibleTiles }
        let candidates = cells.indices.dropFirst().filter { cells[$0].titleHeight > 0 || cells[$0].role == .item }
        let largest = candidates.sorted { cells[$0].rect.area > cells[$1].rect.area }.prefix(100)
        let tiles = largest.sorted().map { index in
            let cell = cells[index]
            // The part of a folder that belongs to itself is its title.
            var rect = cell.rect
            if cell.titleHeight > 0 { rect.maxY = rect.minY + cell.titleHeight }
            let frame = CGRect(rect, scale: scale)
            let tile = AccessibleTile { [weak self] in
                self?.content?.selection.contains(cell.node) == true
            } press: { [weak self] in
                guard let self, self.isUpToDate else { return false }
                self.browser.select(cell.node)
                return true
            } showMenu: { [weak self] in
                self?.showMenu(for: cell.node, at: CGPoint(x: frame.midX, y: frame.midY)) == true
            }
            tile.setAccessibilityParent(self)
            tile.setAccessibilityRole(.button)
            tile.setAccessibilityLabel(content.tree.name(of: cell.node))
            tile.setAccessibilityValue(amount(of: cell.node, in: content))
            // Accessibility counts from the bottom.
            tile.setAccessibilityFrameInParentSpace(
                CGRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height))
            return tile
        }
        accessibleTiles = tiles
        return tiles
    }

    /// Opens the menu of a tile for someone who doesn't use the pointer. Says whether that works.
    private func showMenu(for node: NodeID, at point: CGPoint) -> Bool {
        guard isUpToDate else { return false }
        // VoiceOver gets its answer before that, and not only when the menu is closed again.
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                guard self.isUpToDate else { return }
                _ = self.menu(for: node).popUp(positioning: nil, at: point, in: self)
            }
        }
        return true
    }
}

/// A view that leaves its layer to someone else.
private final class LayerView: NSView {
    let content = CALayer()

    init() {
        super.init(frame: .zero)
        layer = content
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Leaves all events to the view around it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// What VoiceOver gets to see of a tile. What people can do with it says whether it worked.
private final class AccessibleTile: NSAccessibilityElement {
    private let isSelected: @MainActor () -> Bool
    private let press: @MainActor () -> Bool
    private let showMenu: @MainActor () -> Bool

    init(
        isSelected: @escaping @MainActor () -> Bool, press: @escaping @MainActor () -> Bool,
        showMenu: @escaping @MainActor () -> Bool
    ) {
        (self.isSelected, self.press, self.showMenu) = (isSelected, press, showMenu)
        super.init()
    }

    override func isAccessibilitySelected() -> Bool {
        let isSelected = isSelected
        return MainActor.assumeIsolated { isSelected() }
    }

    override func accessibilityPerformPress() -> Bool {
        let press = press
        return MainActor.assumeIsolated { press() }
    }

    override func accessibilityPerformShowMenu() -> Bool {
        let showMenu = showMenu
        return MainActor.assumeIsolated { showMenu() }
    }
}

extension CGRect {
    /// Converts from pixels to points.
    init(_ rect: TreemapRect, scale: CGFloat) {
        self.init(
            x: CGFloat(rect.minX) / scale, y: CGFloat(rect.minY) / scale, width: CGFloat(rect.width) / scale,
            height: CGFloat(rect.height) / scale)
    }

    /// A rectangle on the way from this one (`progress` is 0) to another (`progress` is 1).
    func moved(towards other: CGRect, by progress: CGFloat) -> CGRect {
        CGRect(
            x: minX + (other.minX - minX) * progress, y: minY + (other.minY - minY) * progress,
            width: width + (other.width - width) * progress, height: height + (other.height - height) * progress)
    }
}
