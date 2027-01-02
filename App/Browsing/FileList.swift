import InventoryCore
import SwiftUI

/// Files from different folders in one list, for example what a search has found.
struct FileList<Header: View>: View {
    let browser: Browser
    let tree: FileTree
    let items: [NodeID]
    @ViewBuilder let header: Header

    var body: some View {
        List(selection: selection) {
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
            ItemMenu(browser: browser, items: items.filter(selection.contains))
        } primaryAction: { selection in
            browser.perform(.quickLook, on: items.filter(selection.contains))
        }
        .onKeyPress(.space) {
            guard !browser.selectedItems.isEmpty else { return .ignored }
            browser.perform(.quickLook, on: browser.selectedItems)
            return .handled
        }
    }

    /// The selected items that are in this list.
    private var selection: Binding<Set<NodeID>> {
        Binding {
            Set(browser.selectedItems).intersection(items)
        } set: { new in
            guard new != Set(browser.selectedItems).intersection(items) else { return }
            // One more item doesn't change what's selected elsewhere.
            let isForOneItem = NSApp.currentEvent?.modifierFlags.isForOneItem ?? true
            let elsewhere = isForOneItem ? [] : Set(browser.selectedItems).subtracting(items)
            browser.select(new.union(elsewhere), inOrderOf: items)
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
                    Text(tree.sizeText(of: id, metric: metric))
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.detail)
                        .layoutPriority(1)
                }
                if let folder = tree.parent(of: id) {
                    Text((tree.path(of: folder) as NSString).abbreviatingWithTildeInPath)
                        .font(.caption)
                        .foregroundStyle(.detail)
                        .truncationMode(.head)
                }
            }
            .lineLimit(1)
        }
        .padding(.vertical, 2)
        .explained(by: tree.path(of: id))
    }
}

struct SearchResults: View {
    let browser: Browser

    var body: some View {
        if let tree = browser.tree, let matches = browser.matches {
            if matches.count > 0 {
                FileList(browser: browser, tree: tree, items: matches.items) {
                    Text("\(matches.count.formatted()) found, \(matches.bytes.asFileSize)")
                        .foregroundStyle(.detail)
                }
                .accessibilityIdentifier("searchResults")
                .accessibilityLabel("Search Results")
            } else if browser.filter.isEmpty {
                ContentUnavailableView.search(text: browser.searchText)
            } else {
                ContentUnavailableView {
                    Label("No Results", systemImage: "magnifyingglass")
                } description: {
                    Text("Nothing that fits the filter has “\(browser.searchText)” in its name.")
                } actions: {
                    Button("Clear Filter") { browser.filter = FileFilter() }
                }
            }
        } else {
            Color.clear
        }
    }
}
