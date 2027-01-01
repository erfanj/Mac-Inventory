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
                if browser.highlight != nil || !browser.issues.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        remarks(isShort: false)
                        remarks(isShort: true)
                    }
                }
                Group {
                    if let hovered, let count = hovered.smallItems {
                        Text("\(count.formatted()) small \(count == 1 ? "item" : "items"), \(hovered.bytes.asFileSize)")
                    } else if let group {
                        Text("\(browser.selectedItems.count.asItemCount), \(group.size(browser.options.metric).asFileSize)")
                    } else {
                        Text(tree[id].size(browser.options.metric).asFileSize)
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
            if let highlight = browser.highlight { highlightChip(highlight, isShort: isShort) }
            if !browser.issues.isEmpty { issuesButton(isShort: isShort) }
        }
        .fixedSize()
    }

    /// Reminds people that the map only shows some files brightly, also when the list of kinds is hidden.
    private func highlightChip(_ highlight: Highlight, isShort: Bool) -> some View {
        Button {
            browser.highlight = nil
        } label: {
            HStack(spacing: 5) {
                Swatch(category: highlight.category, size: 9)
                if !isShort { Text(highlight.title) }
                Image(systemName: "xmark")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.quaternary, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(highlight.title)
        .help("Show all kinds")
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
        .help("Folders that couldn’t be read")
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
        .accessibilityIdentifier("path")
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("These folders couldn’t be read, so their size is missing.")
                .font(.headline)
            if !isOld, issues.contains(where: \.isPrivacyRestriction) {
                HStack(alignment: .firstTextBaseline) {
                    Text(
                        "macOS protects some of them. Mac Inventory can read them if you allow Full Disk Access, and then "
                            + "scan again."
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    Button("Open Settings…", action: FullDiskAccess.openSettings)
                }
            }
            List(issues.prefix(500), id: \.self) { issue in
                LabeledContent {
                    Text(issue.isPrivacyRestriction ? "Protected" : String(cString: strerror(issue.errorNumber)))
                } label: {
                    Text(issue.path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .font(.callout)
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
        }
        .padding()
        .frame(width: 520, height: 340)
    }
}
