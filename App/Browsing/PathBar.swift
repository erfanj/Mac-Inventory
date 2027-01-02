import InventoryCore
import SwiftUI

/// Tells what's under the pointer, or what's selected, and where that is.
struct PathBar: View {
    let browser: Browser

    @State private var showsIssues = false

    var body: some View {
        // This is exactly as wide as the map. However long a path is, it mustn't push the map aside.
        GeometryReader { geometry in
            contents
                .padding(.horizontal, 14)
                // The size is at the end. It should be there even if nothing else has room.
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .trailing)
                .clipped()
        }
        .font(.callout)
        .frame(height: 32)
    }

    @ViewBuilder
    private var contents: some View {
        if let tree = browser.tree, !browser.isPreview {
            let hovered = browser.hover.item
            let group = hovered == nil ? browser.selectedGroup : nil
            let id = hovered?.node ?? group?.folder ?? browser.selection ?? browser.displayed
            HStack(spacing: 10) {
                Breadcrumbs(browser: browser, tree: tree, id: id)
                if browser.highlight != nil || !browser.filter.isEmpty || !browser.issues.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        remarks(isShort: false)
                        remarks(isShort: true)
                    }
                }
                if group == nil, hovered?.smallItems == nil,
                    let remark = browser.coloring.remark(on: id, in: tree, metric: browser.options.metric)
                {
                    Text(remark)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .accessibilityIdentifier("pathBarRemark")
                }
                Group {
                    if let hovered, let count = hovered.smallItems {
                        Text("\(count.formatted()) small \(count == 1 ? "item" : "items"), \(hovered.bytes.asFileSize)")
                    } else if let group {
                        Text("\(browser.selectedItems.count.asItemCount), \(group.size(browser.options.metric).asFileSize)")
                    } else {
                        Text(tree.sizeText(of: id, metric: browser.options.metric))
                    }
                }
                .monospacedDigit()
                .fixedSize()
                .accessibilityIdentifier("pathBarSize")
            }
        }
    }

    /// What people should know besides. Without enough room, most of the words are left out.
    private func remarks(isShort: Bool) -> some View {
        HStack(spacing: 10) {
            if let highlight = browser.highlight {
                chip(isShort ? nil : highlight.title) {
                    browser.highlight = nil
                } icon: {
                    Swatch(highlight: highlight, size: 9)
                }
                .accessibilityLabel(highlight.title)
                .explained(by: "Stop highlighting “\(highlight.title)”")
            }
            if !browser.filter.isEmpty {
                chip(isShort ? nil : browser.filter.title) {
                    browser.filter = FileFilter()
                } icon: {
                    Image(systemName: "line.3.horizontal.decrease").imageScale(.small)
                }
                .accessibilityLabel(browser.filter.title)
                .explained(by: "Clear the filter “\(browser.filter.title)”")
            }
            if !browser.issues.isEmpty { issuesButton(isShort: isShort) }
        }
        .fixedSize()
    }

    /// Reminds people that the map only shows some files brightly, also when the inspector is hidden. A click ends that.
    private func chip(
        _ title: String?, clear: @escaping () -> Void, @ViewBuilder icon: () -> some View
    ) -> some View {
        Button(action: clear) {
            HStack(spacing: 5) {
                icon()
                if let title { Text(title) }
                Image(systemName: "xmark")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.quaternary, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private func issuesButton(isShort: Bool) -> some View {
        let count = browser.issues.count.formatted()
        return Button {
            showsIssues.toggle()
        } label: {
            Label(isShort ? count : "\(count) not readable", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(count) not readable")
        .explained(by: "Folders that couldn’t be read")
        .popover(isPresented: $showsIssues, arrowEdge: .bottom) {
            IssueList(issues: browser.issues, isOld: browser.isSavedScan)
        }
    }
}

/// The way from the scanned folder to an item.
private struct Breadcrumbs: View {
    let browser: Browser
    let tree: FileTree
    let id: NodeID

    /// The room for an icon and the beginning and end of a name, in points.
    private static let smallestCrumb: CGFloat = 60

    var body: some View {
        GeometryReader { geometry in
            crumbs(limit: Int(geometry.size.width / Self.smallestCrumb))
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
                .clipped()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Path")
        .accessibilityIdentifier("path")
        // Without much room, most of the names are shortened.
        .shownInFull(tree.path(of: id))
    }

    /// If there are too many folders, those in the middle move into a menu, and the first one follows if there's hardly
    /// any room. The item itself always stays.
    private func crumbs(limit: Int) -> some View {
        let path = tree.ancestors(of: id) + [id]
        let limit = min(max(limit, 1), 6)
        let isComplete = path.count <= limit
        let start = isComplete || limit > 2 ? 1 : 0
        let hidden = isComplete ? [] : path.dropFirst(start).dropLast(max(limit - 2, 1))
        return HStack(spacing: 3) {
            ForEach(path.prefix(start), id: \.self) { crumb($0) }
            if !hidden.isEmpty {
                if start > 0 { separator }
                Menu("…") {
                    ForEach(hidden, id: \.self) { folder in
                        Button(name(of: folder)) { open(folder) }
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Folders in Between")
            }
            ForEach(path.dropFirst(start + hidden.count), id: \.self) { item in
                separator
                crumb(item)
            }
        }
    }

    private var separator: some View {
        Image(systemName: "chevron.compact.forward")
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func crumb(_ item: NodeID) -> some View {
        Button {
            open(item)
        } label: {
            HStack(spacing: 4) {
                FileIcon(id: item, tree: tree, size: 15)
                Text(name(of: item))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(item == id ? .primary : .secondary)
        // The item itself matters most, so its name is the last one to be shortened.
        .layoutPriority(item == id ? 1 : 0)
    }

    private func name(of item: NodeID) -> String {
        item == .root ? browser.target?.name ?? "" : tree.name(of: item)
    }

    private func open(_ item: NodeID) {
        if tree.isExpandable(item, opensPackages: true) { browser.display(item) }
        browser.select(item == .root ? nil : item)
    }
}

private struct IssueList: View {
    let issues: [ScanIssue]
    /// Whether they're from a saved scan. Then it's too late to do something about them.
    let isOld: Bool

    @State private var hasFullDiskAccess = false

    /// Nobody reads more than this.
    private static let limit = 500

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("These folders couldn’t be read, so their size is missing.")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if !isOld, issues.contains(where: \.isPrivacyRestriction) {
                HStack(alignment: .firstTextBaseline) {
                    // On a whole disk, there are always some that only macOS itself can read.
                    Text(
                        hasFullDiskAccess
                            ? "macOS keeps some of them from all other apps, even from those with Full Disk Access."
                            : "macOS protects some of them. Mac Inventory can read them if you allow Full Disk Access, and "
                                + "then scan again."
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    if !hasFullDiskAccess {
                        Button("Open System Settings…", action: FullDiskAccess.openSettings)
                    }
                }
            }
            List(issues.prefix(Self.limit), id: \.self) { issue in
                LabeledContent {
                    Text(issue.isPrivacyRestriction ? "Protected" : String(cString: strerror(issue.errorNumber)))
                } label: {
                    Text(issue.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .shownInFull(issue.path)
                }
                .font(.callout)
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            if issues.count > Self.limit {
                Text("And \((issues.count - Self.limit).formatted()) more.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(width: 520, height: 340)
        .onAppear { hasFullDiskAccess = FullDiskAccess.isGranted }
    }
}
