import InventoryCore
import SwiftUI

/// A scan: the list of files on the left, the map in the middle, and details on the right.
struct BrowserView: View {
    let browser: Browser
    @AppStorage(Inspector.isShownKey) private var showsInspector = true
    @State private var columns = NavigationSplitViewVisibility.all
    /// Goes up whenever the cursor should move to the search field.
    @State private var searchRequests = 0

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar(browser: browser, searchRequests: searchRequests)
                .navigationSplitViewColumnWidth(min: 230, ideal: 290, max: 520)
        } detail: {
            // The size of this column mustn't depend on what's in it. SwiftUI's own inspector does that, and in a
            // narrow window, layout then never ends and macOS stops the app (seen on macOS 27.0).
            Color.clear
                .frame(minWidth: 340, minHeight: 300)
                .overlay { MapAndInspector(browser: browser, showsInspector: showsInspector) }
                .toolbar { toolbarButtons }
        }
        .onChange(of: browser.findRequests) { focusSearch() }
        .modifier(TrashUpdates(browser: browser))
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        // The colours of the map and the inspector reach up to the top edge instead.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }

    private var title: String {
        guard let tree = browser.tree, browser.displayed != .root else { return browser.target?.name ?? "" }
        return tree.name(of: browser.displayed)
    }

    private var subtitle: String {
        guard let tree = browser.tree, !browser.isPreview else { return "Scanning…" }
        let folder = tree[browser.displayed]
        return "\(folder.size(browser.options.metric).asFileSize), \(Int(folder.fileCount).asFileCount)"
    }

    private func focusSearch() {
        guard columns == .detailOnly else {
            searchRequests += 1
            return
        }
        columns = .all
        Task {
            // The search field can't be used before the sidebar is there.
            try? await Task.sleep(for: .milliseconds(350))
            searchRequests += 1
        }
    }

    @ToolbarContentBuilder
    private var toolbarButtons: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Disks & Folders", systemImage: "externaldrive", action: browser.close)
                .help("Choose something else to scan")
        }
        gap(.navigation)
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.backward", action: browser.goBack)
                .disabled(!browser.canGoBack)
                .help("Show the previous folder")
            Button("Forward", systemImage: "chevron.forward", action: browser.goForward)
                .disabled(!browser.canGoForward)
                .help("Show the next folder")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button("Zoom Out", systemImage: "minus.magnifyingglass", action: browser.zoomOut)
                .disabled(!browser.canZoomOut)
                .help("Zoom out to the folder around this one")
            Button("Zoom In", systemImage: "plus.magnifyingglass", action: browser.zoomIn)
                .disabled(browser.zoomInTarget == nil)
                .help("Zoom in on what’s selected")
        }
        gap(.primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            itemButton(.quickLook)
            itemButton(.showInFinder)
            itemButton(.moveToTrash)
        }
        gap(.primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            Menu("View Options", systemImage: "slider.horizontal.3") { ViewOptionsMenu(browser: browser) }
                .help("Change what the map and the list show")
                // Before macOS 27, VoiceOver would call it “Edit”, like the symbol.
                .accessibilityLabel("View Options")
            Button("Scan Again", systemImage: "arrow.clockwise") { browser.rescan() }
                .disabled(!browser.canRescan)
                .help("See what’s there now")
        }
        gap(.primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Button("Inspector", systemImage: "sidebar.trailing") { showsInspector.toggle() }
                .help(showsInspector ? "Hide the inspector" : "Show the inspector")
        }
    }

    /// Buttons share a background on systems with Liquid Glass. This starts a new one.
    @ToolbarContentBuilder
    private func gap(_ placement: ToolbarItemPlacement) -> some ToolbarContent {
        if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: placement) }
    }

    private func itemButton(_ action: ItemAction) -> some View {
        Button(action.title, systemImage: action.symbol) { browser.perform(action, on: browser.selectedItems) }
            .disabled(!browser.isAvailable(action, for: browser.selectedItems))
            .help(action.title)
    }
}

/// Looks into the Trash when someone comes back to the window. They may have used Finder in the meantime, or another window.
private struct TrashUpdates: ViewModifier {
    let browser: Browser
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content.onChange(of: appearsActive) { if appearsActive { browser.checkTrash() } }
    }
}

// MARK: Sidebar

private struct Sidebar: View {
    @Bindable var browser: Browser
    let searchRequests: Int
    @FocusState private var isInResults: Bool

    var body: some View {
        VStack(spacing: 10) {
            SearchField(text: $browser.searchText, prompt: "Find by Name", focusRequests: searchRequests) {
                guard browser.isSearching, let first = browser.matches?.items.first else { return }
                browser.select(first)
                isInResults = true
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            ZStack {
                // Stays there during a search, so that open folders are still open afterwards.
                VStack(spacing: 4) {
                    header
                    FileOutline(browser: browser)
                }
                .opacity(browser.isSearching ? 0 : 1)
                .disabled(browser.isSearching)
                .accessibilityHidden(browser.isSearching)
                if browser.isSearching { SearchResults(browser: browser).focused($isInResults) }
            }
        }
        .padding(.top, 9)
    }

    /// The scanned folder itself. A click shows all of it.
    @ViewBuilder
    private var header: some View {
        if let target = browser.target, let root = browser.tree?[.root] {
            Button {
                browser.select(nil)
                browser.display(.root)
            } label: {
                HStack(spacing: 10) {
                    FileIcon(target: target, isSaved: browser.isSavedScan, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(target.name)
                            .font(.headline)
                        Text("\(root.size(browser.options.metric).asFileSize), \(Int(root.fileCount).asFileCount)")
                            .font(.callout)
                            .foregroundStyle(.detail)
                            .monospacedDigit()
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .hoverBackground()
            .padding(.horizontal, 10)
            .accessibilityIdentifier("scannedFolder")
        }
    }
}

// MARK: Map and inspector

/// Tells that the map shows how things were some time ago, or what has changed since then.
private struct TimeNote: View {
    let browser: Browser

    var body: some View {
        if let date = browser.target?.date, browser.isSavedScan || browser.comparison != nil {
            HStack(spacing: 12) {
                Label(title(date), systemImage: "clock.arrow.circlepath")
                    .lineLimit(1)
                    .shownInFull(title(date))
                Spacer(minLength: 0)
                buttons
                    .controlSize(.small)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.bottom, 7)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(browser.comparison == nil ? "savedScanNote" : "comparisonNote")
        }
    }

    private func title(_ date: Date) -> String {
        guard let earlier = browser.comparison?.date else {
            return "Saved scan from \(date.formatted(date: .long, time: .shortened))"
        }
        guard browser.isSavedScan else {
            return "Changes since \(earlier.formatted(date: .long, time: .shortened))"
        }
        let dates = [earlier, date].map { $0.formatted(date: .abbreviated, time: .shortened) }
        return "Changes from \(dates[0]) to \(dates[1])"
    }

    @ViewBuilder
    private var buttons: some View {
        if browser.comparison != nil {
            Button("Stop Comparing", action: browser.stopComparing)
        } else {
            let folder = browser.target?.url.filePath ?? ""
            Button("Show Changes") { browser.rescan(isComparing: true) }
                .disabled(!browser.canRescan)
                .explained(by: "See what has changed in \(folder) since then")
            Button("Scan Again") { browser.rescan() }
                .disabled(!browser.canRescan)
                .explained(by: "See what’s in \(folder) now")
        }
    }
}

private struct MapAndInspector: View {
    let browser: Browser
    let showsInspector: Bool

    @AppStorage("inspectorWidth") private var inspectorWidth = 270.0
    @State private var widthBeforeDrag: Double?

    private static let widths = 230.0...420.0
    private static let smallestMapWidth = 300.0

    var body: some View {
        GeometryReader { geometry in
            let room = Double(geometry.size.width) - Self.smallestMapWidth
            HStack(spacing: 0) {
                MapPane(browser: browser)
                // The map matters most. Without enough room for both, the inspector has to wait.
                if showsInspector, room >= Self.widths.lowerBound {
                    edge
                    InspectorView(browser: browser)
                        .frame(width: min(inspectorWidth, room))
                        .background(.background)
                }
            }
        }
    }

    /// The line between the map and the inspector. Dragging it changes the inspector's width.
    private var edge: some View {
        Divider()
            .ignoresSafeArea()
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(.rect)
                    .pointerStyle(.columnResize)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                let before = widthBeforeDrag ?? inspectorWidth
                                widthBeforeDrag = before
                                let width = before - Double(drag.translation.width)
                                inspectorWidth = min(max(width, Self.widths.lowerBound), Self.widths.upperBound)
                            }
                            .onEnded { _ in widthBeforeDrag = nil })
            }
            .zIndex(1)
    }
}

/// Comes up from the bottom edge of the map. For people who want less motion, it only fades in.
private struct RisingPanel: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    func body(content: Content) -> some View { content.padding(24).transition(transition) }

    private var transition: AnyTransition {
        reducesMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }
}

private struct MapPane: View {
    let browser: Browser
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            TimeNote(browser: browser)
            TreemapView(browser: browser)
                .clipShape(.rect(cornerRadius: 6))
                .padding(.horizontal, 8)
                .overlay {
                    if let tree = browser.tree, tree[browser.displayed].size(browser.options.metric) == 0 {
                        ContentUnavailableView("Nothing Here Takes Up Space", systemImage: "square.dashed")
                    }
                }
                .overlay(alignment: .bottom) {
                    if let file = browser.filesInProgress.last {
                        WritingStatus(browser: browser, file: file).modifier(RisingPanel())
                    } else if browser.showsProgress {
                        ScanStatus(browser: browser).modifier(RisingPanel())
                    }
                }
                .animation(.smooth, value: browser.showsProgress)
                .animation(.smooth, value: browser.filesInProgress.isEmpty)
            PathBar(browser: browser)
        }
        // The gaps between the largest folders have this colour. This way there's no visible edge around the map.
        .background(Color(TreemapShading.standard(dark: colorScheme == .dark).background))
    }
}
