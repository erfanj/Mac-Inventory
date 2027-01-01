import InventoryCore
import SwiftUI

/// What the displayed folder consists of, broken down by what the colours on the map stand for. A click lets the files
/// of one colour stand out.
struct LegendView: View {
    @Bindable var browser: Browser
    let tree: FileTree

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if browser.comparison == nil || Variant.has("steady") {
                    Picker("Color by", selection: $browser.options.coloring) {
                        ForEach(ViewOptions.Coloring.allCases) { Text($0.title) }
                    }
                    .fixedSize()
                    .accessibilityIdentifier("coloring")
                }
                Spacer(minLength: 0)
                FilterMenu(browser: browser)
            }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.bottom, 6)

            if let legend = browser.legend {
                if legend.isEmpty {
                    NoFilesView(browser: browser)
                } else {
                    ScrollView {
                        if Variant.has("plain") || Variant.has("steady plain") {
                            VStack(spacing: 2) { rows(of: legend) }
                                .padding(.horizontal, 8)
                                .padding(.bottom, 12)
                        } else {
                            LazyVStack(spacing: 2) { rows(of: legend) }
                                .padding(.horizontal, 8)
                                .padding(.bottom, 12)
                        }
                    }
                }
            } else {
                Spacer()
            }
            FilterNote(browser: browser)
        }
    }

    @ViewBuilder
    private func rows(of legend: Legend) -> some View {
        switch legend {
        case .kinds(let usage): KindRows(browser: browser, usage: usage)
        case .ages(let usage): AgeRows(browser: browser, usage: usage)
        case .changes(let summary, let earlier):
            ChangeRows(browser: browser, tree: tree, earlier: earlier, summary: summary)
        }
    }
}

enum Variant {
    private static let all = ProcessInfo.processInfo.environment["VARIANT"] ?? ""
    static func has(_ name: String) -> Bool { all.contains(name) }
}

// MARK: - Rows

/// What everything of one colour amounts to.
private struct LegendRow: View {
    let browser: Browser
    let highlight: Highlight
    let amount: String
    let files: Int
    /// How much of the whole this is. Nil if it isn't a part of anything.
    var share: Double?

    var body: some View {
        Button {
            browser.toggleHighlight(highlight)
        } label: {
            VStack(spacing: 5) {
                HStack(spacing: 7) {
                    Swatch(highlight: highlight)
                    Text(highlight.title)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(amount)
                        .monospacedDigit()
                        .fixedSize()
                }
                if let share { ShareBar(share: share, highlight: highlight) }
                HStack {
                    Text(files.asFileCount)
                    Spacer(minLength: 4)
                    if let share { Text(share, format: .percent.precision(.fractionLength(share < 0.1 ? 1 : 0))) }
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(browser.highlight == highlight ? [.isButton, .isSelected] : .isButton)
    }
}

private struct ShareBar: View {
    let share: Double
    let highlight: Highlight
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(Color(highlight.color(dark: colorScheme == .dark)))
                .frame(width: max(3, geometry.size.width * share))
        }
        .frame(height: 5)
        .background(.quaternary, in: .capsule)
        .accessibilityHidden(true)
    }
}

private struct KindRows: View {
    let browser: Browser
    let usage: [CategoryUsage]

    @State private var openCategories: Set<FileCategory> = []

    /// Rare kinds would make the list very long.
    private static let kindLimit = 15

    var body: some View {
        let total = max(usage.reduce(0) { $0 + $1.bytes }, 1)
        ForEach(usage) { usage in
            category(usage, share: Double(usage.bytes) / Double(total))
            if openCategories.contains(usage.category) {
                // If there's only one more, its name takes up no more room than saying so.
                let isCut = usage.kinds.count > Self.kindLimit + 1
                ForEach(isCut ? usage.kinds.prefix(Self.kindLimit) : usage.kinds[...]) { kind($0) }
                if isCut {
                    Text("and \((usage.kinds.count - Self.kindLimit).formatted()) other kinds")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 46)
                        .padding(.vertical, 4)
                }
            }
        }
    }

    private func category(_ usage: CategoryUsage, share: Double) -> some View {
        let isOpen = openCategories.contains(usage.category)
        return HStack(alignment: .top, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { _ = openCategories.toggle(usage.category) }
            } label: {
                Image(systemName: "chevron.forward")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen ? "Hide kinds of \(usage.category.title)" : "Show kinds of \(usage.category.title)")

            LegendRow(
                browser: browser, highlight: .category(usage.category), amount: usage.bytes.asFileSize,
                files: usage.files, share: share
            )
            .accessibilityIdentifier("category-\(usage.category)")
        }
        .padding(.vertical, 7)
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .hoverBackground(isOn: browser.highlight == .category(usage.category))
        .help("Highlight on the map")
    }

    private func kind(_ usage: KindUsage) -> some View {
        Button {
            browser.toggleHighlight(.kind(usage.kind))
        } label: {
            HStack(spacing: 6) {
                Text(usage.kind.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !usage.kind.fileExtension.isEmpty {
                    Text(".\(usage.kind.fileExtension)")
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(usage.bytes.asFileSize)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .font(.callout)
            .padding(.vertical, 4)
            .padding(.leading, 38)
            .padding(.trailing, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverBackground(isOn: browser.highlight == .kind(usage.kind))
        .help(usage.files.asFileCount)
    }
}

private struct AgeRows: View {
    let browser: Browser
    let usage: [AgeUsage]

    var body: some View {
        let total = max(usage.reduce(0) { $0 + $1.bytes }, 1)
        ForEach(usage) { usage in
            LegendRow(
                browser: browser, highlight: .age(usage.age), amount: usage.bytes.asFileSize, files: usage.files,
                share: Double(usage.bytes) / Double(total)
            )
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .hoverBackground(isOn: browser.highlight == .age(usage.age))
            .help("Highlight on the map")
            .accessibilityIdentifier("age-\(usage.age)")
        }
    }
}

// MARK: - Changes

/// What has changed since an earlier scan: how much in all, and what changed most.
private struct ChangeRows: View {
    let browser: Browser
    let tree: FileTree
    let earlier: FileTree
    let summary: TreeComparison.Summary

    var body: some View {
        headline
        ForEach(summary.totals) { total in
            let isDifferent = total.change != .same && total.change != .unknown
            LegendRow(
                browser: browser, highlight: .change(total.change),
                amount: isDifferent ? total.bytes.asSignedFileSize : total.bytes.asFileSize, files: total.files
            )
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .hoverBackground(isOn: browser.highlight == .change(total.change))
            .help(help(for: total.change))
            .accessibilityIdentifier("change-\(total.change)")
        }
        if let difference = summary.otherSpace, difference != 0 { otherSpace(difference) }
        if !summary.items.isEmpty {
            Text("Largest Changes")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.top, 14)
                .padding(.bottom, 4)
            ForEach(summary.items) { ChangedItemRow(browser: browser, tree: tree, earlier: earlier, item: $0) }
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(summary.difference == 0 ? "No Difference" : summary.difference.asSignedFileSize)
                .font(.title2.bold())
                .monospacedDigit()
                .accessibilityIdentifier("difference")
            if let date = browser.comparison?.date ?? (Variant.has("date") ? Date.now : nil) {
                Text("since \(date.formatted(date: .long, time: .shortened))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .help("On the map, a stronger color means that a larger part of a file or folder has changed.")
    }

    private func help(for change: TreeComparison.Change) -> String {
        switch change {
        case .gone: "These files aren’t there any more, so the map can’t show them."
        case .unknown: "One of the scans couldn’t look into these folders, or left them out."
        default: "Highlight on the map"
        }
    }

    /// It can grow as well, for example because of snapshots. No file shows that.
    private func otherSpace(_ difference: Int64) -> some View {
        Button(action: browser.selectOtherSpace) {
            HStack(spacing: 7) {
                Image(systemName: "gearshape")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                    .accessibilityHidden(true)
                Text("System & Hidden Space")
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(difference.asSignedFileSize)
                    .monospacedDigit()
                    .fixedSize()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .hoverBackground()
        .help("Space that isn’t in any file found by the scans, for example in snapshots")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("otherSpace")
    }
}

/// A file that has changed, or a folder that's new or gone.
private struct ChangedItemRow: View {
    let browser: Browser
    let tree: FileTree
    let earlier: FileTree
    let item: TreeComparison.Item

    var body: some View {
        switch item.id {
        case .current(let id):
            // Edits leave numbers as they are, but the list is only brought up to date a moment later.
            if !tree[id].flags.contains(.removed) {
                Button {
                    browser.select(id)
                } label: {
                    label(id, in: tree)
                }
                .buttonStyle(.plain)
                .hoverBackground(isOn: browser.selectedItems.contains(id))
                .contextMenu { ItemMenu(browser: browser, items: [id]) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
            }
        case .earlier(let id):
            label(id, in: earlier)
                .accessibilityElement(children: .combine)
        }
    }

    private func label(_ id: NodeID, in tree: FileTree) -> some View {
        HStack(spacing: 8) {
            FileIcon(id: id, tree: tree, size: 24)
                .opacity(item.change == .gone ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(tree.name(of: id))
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(item.difference.asSignedFileSize)
                        .font(.callout)
                        .monospacedDigit()
                        .layoutPriority(1)
                }
                HStack {
                    if let folder = tree.parent(of: id) {
                        Text((tree.path(of: folder) as NSString).abbreviatingWithTildeInPath)
                            .truncationMode(.head)
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        Swatch(highlight: .change(item.change), size: 8)
                        Text(item.change.title)
                    }
                    .layoutPriority(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .contentShape(.rect)
        .help(tree.path(of: id))
    }
}

extension Set {
    /// Adds an element, or removes it if it's already there. Returns whether it's in the set now.
    fileprivate mutating func toggle(_ element: Element) -> Bool {
        if remove(element) == nil { insert(element).inserted } else { false }
    }
}
