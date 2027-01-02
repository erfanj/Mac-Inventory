import InventoryCore
import SwiftUI

/// The map of the displayed folder.
struct TreemapView: View {
    let browser: Browser

    var body: some View {
        if TreemapNSView.renderer == nil {
            ContentUnavailableView(
                "The Map Can’t Be Drawn", systemImage: "square.grid.3x3.topleft.filled",
                description: Text("It needs a graphics processor that supports Metal."))
        } else {
            Representable(
                browser: browser,
                content: browser.tree.map { tree in
                    TreemapNSView.Content(
                        tree: tree, revision: browser.revision, date: browser.target?.date, isPreview: browser.isPreview,
                        root: browser.displayed, selection: browser.selectedItems, options: browser.options,
                        coloring: browser.coloring, colorRevision: browser.colorRevision, highlight: browser.highlight,
                        picked: browser.picked, matches: browser.matches, focusRevision: browser.focusRevision)
                })
        }
    }

    private struct Representable: NSViewRepresentable {
        let browser: Browser
        let content: TreemapNSView.Content?

        func makeNSView(context: Context) -> TreemapNSView { TreemapNSView(browser: browser) }

        func updateNSView(_ view: TreemapNSView, context: Context) { view.show(content) }

        static func dismantleNSView(_ view: TreemapNSView, coordinator: ()) { view.show(nil) }
    }
}
