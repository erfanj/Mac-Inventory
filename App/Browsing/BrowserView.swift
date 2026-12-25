import InventoryCore
import SwiftUI

/// A scan: the list of files on the left, the map in the middle, and details on the right.
struct BrowserView: View {
    @Bindable var browser: Browser
    @AppStorage("showsInspector") private var showsInspector = true

    var body: some View {
        NavigationSplitView {
            Sidebar(browser: browser)
                .navigationSplitViewColumnWidth(min: 230, ideal: 290, max: 520)
        } detail: {
            MapPane(browser: browser)
                .frame(minWidth: 360, minHeight: 300)
                .inspector(isPresented: $showsInspector) {
                    InspectorView(browser: browser)
                        .inspectorColumnWidth(min: 230, ideal: 270, max: 420)
                }
                .toolbar { toolbarButtons }
        }
        .searchable(text: $browser.searchText, placement: .sidebar, prompt: "Find by Name")
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
    }

    private var title: String {
        guard let tree = browser.tree, browser.displayed != .root else { return browser.target?.name ?? "" }
        return tree.name(of: browser.displayed)
    }

    private var subtitle: String {
        guard let tree = browser.tree, !browser.isPreview else { return "Scanning…" }
        let folder = tree[browser.displayed]
        return "\(folder.size(browser.options.metric).asFileSize), \(Int(folder.fileCount).formatted()) files"
    }

    @ToolbarContentBuilder
    private var toolbarButtons: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Disks & Folders", systemImage: "externaldrive", action: browser.close)
                .help("Choose something else to scan")
        }
        ToolbarItemGroup(placement: .navigation) {
            Button("Back", systemImage: "chevron.backward", action: browser.goBack)
                .disabled(!browser.canGoBack)
            Button("Forward", systemImage: "chevron.forward", action: browser.goForward)
                .disabled(!browser.canGoForward)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button("Zoom Out", systemImage: "minus.magnifyingglass", action: browser.zoomOut)
                .disabled(!browser.canZoomOut)
            Button("Zoom In", systemImage: "plus.magnifyingglass", action: browser.zoomIn)
                .disabled(browser.zoomInTarget == nil)
        }
        gap
        ToolbarItemGroup(placement: .primaryAction) {
            itemButton(.quickLook)
            itemButton(.showInFinder)
            itemButton(.moveToTrash)
        }
        gap
        ToolbarItemGroup(placement: .primaryAction) {
            Menu("View Options", systemImage: "slider.horizontal.3") { ViewOptionsMenu(browser: browser) }
            Button("Scan Again", systemImage: "arrow.clockwise") { browser.rescan() }
                .disabled(!browser.canRescan)
            Button("Inspector", systemImage: "sidebar.trailing") { showsInspector.toggle() }
        }
    }

    /// Buttons share a background on systems with Liquid Glass. This starts a new one.
    @ToolbarContentBuilder
    private var gap: some ToolbarContent {
        if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
    }

    private func itemButton(_ action: ItemAction) -> some View {
        Button(action.title, systemImage: action.symbol) {
            if let selection = browser.selection { browser.perform(action, on: selection) }
        }
        .disabled(browser.selection.map { !browser.isAvailable(action, for: $0) } ?? true)
        .help(action.title)
    }
}

// MARK: Sidebar

private struct Sidebar: View {
    let browser: Browser

    var body: some View {
        ZStack {
            // Stays there during a search, so that open folders are still open afterwards.
            VStack(spacing: 4) {
                header
                FileOutline(browser: browser)
            }
            .opacity(browser.isSearching ? 0 : 1)
            .disabled(browser.isSearching)
            .accessibilityHidden(browser.isSearching)
            if browser.isSearching { SearchResults(browser: browser) }
        }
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
                    Image(nsImage: NSWorkspace.shared.icon(forFile: target.url.filePath))
                        .resizable()
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(target.name)
                            .font(.headline)
                        Text("\(root.size(browser.options.metric).asFileSize), \(Int(root.fileCount).formatted()) files")
                            .font(.callout)
                            .foregroundStyle(.secondary)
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

// MARK: Map

private struct MapPane: View {
    let browser: Browser
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            TreemapView(browser: browser)
                .clipShape(.rect(cornerRadius: 6))
                .padding(.horizontal, 8)
                .overlay {
                    if let tree = browser.tree, tree[browser.displayed].size(browser.options.metric) == 0 {
                        ContentUnavailableView("Nothing Here Takes Up Space", systemImage: "square.dashed")
                    }
                }
                .overlay(alignment: .bottom) {
                    if browser.isScanning {
                        ScanStatus(browser: browser)
                            .padding(24)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.smooth, value: browser.isScanning)
            PathBar(browser: browser)
        }
        // The gaps between the largest folders have this colour. This way there's no visible edge around the map.
        .background(Color(TreemapShading.standard(dark: colorScheme == .dark).background))
    }
}
