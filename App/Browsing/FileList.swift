import InventoryCore
import SwiftUI

/// Files from different folders in one list, for example what a search has found.
struct FileList<Header: View>: View {
    let browser: Browser
    let tree: FileTree
    let items: [NodeID]
    @ViewBuilder let header: Header

    var body: some View {
        List(selection: Binding { browser.selection } set: { browser.select($0) }) {
            Section {
                ForEach(items, id: \.self) { FileRow(tree: tree, id: $0, metric: browser.options.metric) }
            } header: {
                header
            }
        }
        // In the style of a sidebar, small text is too faint to read.
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: NodeID.self) { selection in
            if let id = selection.first { ItemMenu(browser: browser, id: id) }
        } primaryAction: { selection in
            if let id = selection.first { browser.perform(.quickLook, on: id) }
        }
        .onKeyPress(.space) {
            guard let selection = browser.selection else { return .ignored }
            browser.perform(.quickLook, on: selection)
            return .handled
        }
    }
}

private struct FileRow: View {
    let tree: FileTree
    let id: NodeID
    let metric: SizeMetric

    var body: some View {
        HStack(spacing: 8) {
            FileIcon(id: id, tree: tree, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(tree.name(of: id))
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(tree[id].size(metric).asFileSize)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                }
                if let folder = tree.parent(of: id) {
                    Text((tree.path(of: folder) as NSString).abbreviatingWithTildeInPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .truncationMode(.head)
                }
            }
            .lineLimit(1)
        }
        .padding(.vertical, 2)
        .help(tree.path(of: id))
    }
}

struct SearchResults: View {
    let browser: Browser

    var body: some View {
        if let tree = browser.tree, let matches = browser.matches {
            if matches.count == 0 {
                ContentUnavailableView.search(text: browser.searchText)
            } else {
                FileList(browser: browser, tree: tree, items: matches.items) {
                    Text("\(matches.count.formatted()) found, \(matches.bytes.asFileSize)")
                }
                .accessibilityIdentifier("searchResults")
            }
        } else {
            Color.clear
        }
    }
}
