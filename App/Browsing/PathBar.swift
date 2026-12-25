import InventoryCore
import SwiftUI

/// Tells what's under the pointer, or what's selected, and where that is.
struct PathBar: View {
    let browser: Browser

    @State private var showsIssues = false

    var body: some View {
        HStack(spacing: 10) {
            if let tree = browser.tree, !browser.isPreview {
                let hovered = browser.hover.item
                let id = hovered?.node ?? browser.selection ?? browser.displayed
                Breadcrumbs(browser: browser, tree: tree, id: id)
                Spacer(minLength: 4)
                if let highlight = browser.highlight { highlightChip(highlight) }
                if !browser.issues.isEmpty { issuesButton }
                Group {
                    if let hovered, let count = hovered.smallItems {
                        Text("\(count.formatted()) small items, \(hovered.bytes.asFileSize)")
                    } else {
                        Text(tree[id].size(browser.options.metric).asFileSize)
                    }
                }
                .monospacedDigit()
                .fixedSize()
                .accessibilityIdentifier("pathBarSize")
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .frame(height: 32)
        .frame(maxWidth: .infinity)
    }

    /// Reminds people that the map only shows some files brightly, also when the list of kinds is hidden.
    private func highlightChip(_ highlight: Highlight) -> some View {
        Button {
            browser.highlight = nil
        } label: {
            HStack(spacing: 5) {
                Swatch(category: highlight.category, size: 9)
                Text(highlight.title)
                Image(systemName: "xmark")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.quaternary, in: .capsule)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Show all kinds")
    }

    private var issuesButton: some View {
        Button {
            showsIssues.toggle()
        } label: {
            Label("\(browser.issues.count.formatted()) not readable", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Folders that couldn’t be read")
        .popover(isPresented: $showsIssues, arrowEdge: .bottom) { IssueList(issues: browser.issues) }
    }
}

/// The way from the scanned folder to an item.
private struct Breadcrumbs: View {
    let browser: Browser
    let tree: FileTree
    let id: NodeID

    var body: some View {
        let path = tree.ancestors(of: id) + [id]
        // If it's long, the folders in the middle move into a menu.
        let hidden = path.count > 6 ? path.dropFirst().dropLast(4) : []
        HStack(spacing: 3) {
            crumb(path[0])
            if !hidden.isEmpty {
                separator
                Menu("…") {
                    ForEach(hidden, id: \.self) { folder in
                        Button(tree.name(of: folder)) { open(folder) }
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            ForEach(path.dropFirst(1 + hidden.count), id: \.self) { item in
                separator
                crumb(item)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("path")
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
                Image(nsImage: FileIcons.icon(for: item, in: tree))
                    .resizable()
                    .frame(width: 15, height: 15)
                Text(item == .root ? browser.target?.name ?? "" : tree.name(of: item))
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

    private func open(_ item: NodeID) {
        if tree.isExpandable(item, opensPackages: true) { browser.display(item) }
        browser.select(item == .root ? nil : item)
    }
}

private struct IssueList: View {
    let issues: [ScanIssue]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("These folders couldn’t be read, so their size is missing.")
                .font(.headline)
            if issues.contains(where: \.isPrivacyRestriction) {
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
