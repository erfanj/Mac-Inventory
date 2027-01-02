import InventoryCore
import SwiftUI

/// Items from all over the scan that someone has put aside. They stay at the bottom of the inspector until they're moved
/// to the Trash, all at once.
struct CollectedView: View {
    let browser: Browser
    let tree: FileTree

    @State private var measurement = Measurement()
    /// Whether the items should be measured although they have a lot of files.
    @State private var isWanted = false

    private static let rowHeight: CGFloat = 26
    /// How many rows there's room for. Half a row shows that there are more.
    private static let rowLimit = 4.5

    var body: some View {
        let group = browser.collected
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("Collected", systemImage: "tray.full")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Text("\(group.count.asItemCount), \(group.size(browser.options.metric).asFileSize)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("collectedSize")
            }
            .lineLimit(1)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(group.items, id: \.self) { id in
                        CollectedRow(browser: browser, tree: tree, id: id)
                            .frame(height: Self.rowHeight)
                    }
                }
                // There can be thousands. But a lazy stack shouldn't decide how high this is, see `ScrollingRows`.
                .frame(height: Self.rowHeight * CGFloat(group.count), alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: Self.rowHeight * min(CGFloat(group.count), Self.rowLimit))
            .padding(.horizontal, -6)

            ReclaimableRow(measurement: measurement, size: group.allocated, isWanted: $isWanted)
                .labeledContentStyle(SpreadLabeledContentStyle())
                .font(.callout)

            HStack {
                Button("Clear", action: browser.emptyCollected)
                    .explained(by: "Take everything out of this list. Nothing happens to the files.")
                Spacer()
                Button("Move to Trash…") { browser.perform(.moveToTrash, on: group.items) }
                    .disabled(!browser.isAvailable(.moveToTrash, for: group.items))
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
        .padding([.horizontal, .bottom], 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("collected")
        .task(id: Measurement.Subject(items: group.items, revision: browser.revision, isWanted: isWanted)) {
            await measurement.measure(group.items, in: tree, with: browser.reclaimableSpace, isWanted: isWanted)
        }
    }
}

private struct CollectedRow: View {
    let browser: Browser
    let tree: FileTree
    let id: NodeID

    var body: some View {
        HStack(spacing: 6) {
            Button {
                browser.select(id)
            } label: {
                HStack(spacing: 6) {
                    FileIcon(id: id, tree: tree, size: 16)
                    Text(tree.name(of: id))
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(tree.sizeText(of: id, metric: browser.options.metric))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                }
                .lineLimit(1)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .explained(by: tree.path(of: id))

            Button("Remove “\(tree.name(of: id))” from Collected", systemImage: "xmark") {
                browser.removeFromCollected([id])
            }
            .buttonStyle(.plain)
            .labelStyle(.iconOnly)
            .imageScale(.small)
            .foregroundStyle(.secondary)
            .explained(by: "Remove from Collected")
        }
        .font(.callout)
        .padding(.horizontal, 6)
        .frame(maxHeight: .infinity)
        .hoverBackground()
        .contextMenu { ItemMenu(browser: browser, items: [id]) }
    }
}
