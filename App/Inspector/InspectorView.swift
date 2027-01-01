import InventoryCore
import SwiftUI

/// The panel on the right: what the displayed folder consists of, its largest files, and details about one item.
struct InspectorView: View {
    let browser: Browser

    @AppStorage("inspectorTab") private var tab = Tab.kinds

    enum Tab: String, CaseIterable, Identifiable {
        case kinds, largest, info

        var id: Self { self }

        var title: String {
            switch self {
            case .kinds: "Kinds"
            case .largest: "Largest"
            case .info: "Info"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.title) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)
            .accessibilityIdentifier("inspectorTabs")

            if let tree = browser.tree, !browser.isPreview {
                switch tab {
                case .kinds: KindsView(browser: browser)
                case .largest: LargestFilesView(browser: browser, tree: tree)
                case .info:
                    if let group = browser.selectedGroup {
                        GroupInfoView(browser: browser, tree: tree, group: group)
                    } else {
                        InfoView(browser: browser, tree: tree, id: browser.selection ?? browser.displayed)
                    }
                }
                if !browser.collected.isEmpty { CollectedView(browser: browser, tree: tree) }
            } else {
                Text("Available when the scan is done.")
                    .foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct LargestFilesView: View {
    let browser: Browser
    let tree: FileTree

    var body: some View {
        FileList(browser: browser, tree: tree, items: browser.largestFiles) {
            Text("\(browser.highlight?.title ?? "Files") in \(folderName)")
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var folderName: String {
        browser.displayed == .root ? browser.target?.name ?? "" : tree.name(of: browser.displayed)
    }
}
