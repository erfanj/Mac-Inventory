import InventoryCore
import SwiftUI

/// What the displayed folder consists of. Explains the colours on the map, and highlights files of one kind.
struct KindsView: View {
    let browser: Browser

    @State private var openCategories: Set<FileCategory> = []

    /// Rare kinds would make the list very long.
    private static let kindLimit = 15

    var body: some View {
        let total = max(browser.usage.reduce(0) { $0 + $1.bytes }, 1)
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(browser.usage) { usage in
                    category(usage, share: Double(usage.bytes) / Double(total))
                    if openCategories.contains(usage.category) {
                        ForEach(usage.kinds.prefix(Self.kindLimit)) { kind($0) }
                        if usage.kinds.count > Self.kindLimit {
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
            .padding(.horizontal, 8)
            .padding(.bottom, 12)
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

            Button {
                toggle(.category(usage.category))
            } label: {
                VStack(spacing: 5) {
                    HStack(spacing: 7) {
                        Swatch(category: usage.category)
                        Text(usage.category.title)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(usage.bytes.asFileSize)
                            .monospacedDigit()
                            .fixedSize()
                    }
                    ShareBar(share: share, category: usage.category)
                    HStack {
                        Text("\(usage.files.formatted()) files")
                        Spacer(minLength: 4)
                        Text(share, format: .percent.precision(.fractionLength(share < 0.1 ? 1 : 0)))
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(browser.highlight == .category(usage.category) ? [.isButton, .isSelected] : .isButton)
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
            toggle(.kind(usage.kind))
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
        .help("\(usage.files.formatted()) files")
    }

    private func toggle(_ highlight: Highlight) {
        browser.highlight = browser.highlight == highlight ? nil : highlight
    }
}

private struct ShareBar: View {
    let share: Double
    let category: FileCategory
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(Color(category.color(dark: colorScheme == .dark)))
                .frame(width: max(3, geometry.size.width * share))
        }
        .frame(height: 5)
        .background(.quaternary, in: .capsule)
        .accessibilityHidden(true)
    }
}

extension Set {
    /// Adds an element, or removes it if it's already there. Returns whether it's in the set now.
    fileprivate mutating func toggle(_ element: Element) -> Bool {
        if remove(element) == nil { insert(element).inserted } else { false }
    }
}
