import InventoryCore
import SwiftUI

/// The panel on the right, for those who want to show something there.
enum Inspector {
    enum Tab: String, CaseIterable, Identifiable {
        // It's saved under this name since colours could only stand for kinds.
        case legend = "kinds"
        case largest, suggestions, info

        var id: Self { self }
    }

    fileprivate static let tabKey = "inspectorTab"
    static let isShownKey = "showsInspector"

    /// Makes sure that the panel is there, and optionally turns to one of its tabs.
    static func show(_ tab: Tab? = nil) {
        UserDefaults.standard.set(true, forKey: isShownKey)
        if let tab { UserDefaults.standard.set(tab.rawValue, forKey: tabKey) }
    }
}

/// The panel on the right: what the displayed folder consists of, its largest files, what someone can do without, and
/// details about one item.
struct InspectorView: View {
    let browser: Browser

    @AppStorage(Inspector.tabKey) private var tab = Inspector.Tab.legend

    var body: some View {
        VStack(spacing: 0) {
            // All titles should be there in full, also in a narrow inspector.
            ViewThatFits(in: .horizontal) {
                tabs.fixedSize()
                tabs.controlSize(.small).fixedSize()
                tabs.controlSize(.mini)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)

            if let tree = browser.tree, !browser.isPreview {
                switch tab {
                case .legend: LegendView(browser: browser, tree: tree)
                case .largest: LargestFilesView(browser: browser, tree: tree)
                case .suggestions: SuggestionsView(browser: browser, tree: tree)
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

    private var tabs: some View {
        Picker("Show", selection: $tab) {
            ForEach(Inspector.Tab.allCases) { Text(title(of: $0)) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("inspectorTabs")
    }

    private func title(of tab: Inspector.Tab) -> String {
        switch tab {
        case .legend:
            switch browser.coloring {
            case .kind: "Kinds"
            case .age: "Ages"
            case .change: "Changes"
            }
        case .largest: "Largest"
        // "Suggestions" would be too long.
        case .suggestions: "Clean Up"
        case .info: "Info"
        }
    }
}

private struct LargestFilesView: View {
    let browser: Browser
    let tree: FileTree

    var body: some View {
        if browser.largestFiles.isEmpty, browser.legend != nil {
            NoFilesView(browser: browser)
        } else {
            FileList(browser: browser, tree: tree, items: browser.largestFiles) {
                Text("\(browser.highlight?.title ?? "Files") in \(folderName)")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .accessibilityLabel("Largest Files")
        }
        FilterNote(browser: browser)
    }

    private var folderName: String {
        browser.displayed == .root ? browser.target?.name ?? "" : tree.name(of: browser.displayed)
    }
}
