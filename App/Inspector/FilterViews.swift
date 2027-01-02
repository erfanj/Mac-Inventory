import InventoryCore
import SwiftUI

/// Opens the choices for which files count, from a small button.
struct FilterMenu: View {
    let browser: Browser

    var body: some View {
        Menu("Filter", systemImage: "line.3.horizontal.decrease.circle\(browser.filter.isEmpty ? "" : ".fill")") {
            FilterPickers(browser: browser)
                .pickerStyle(.inline)
            Divider()
            Button("Clear Filter") { browser.filter = FileFilter() }
                .disabled(browser.filter.isEmpty)
        }
        .labelStyle(.iconOnly)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .explained(by: "Filter by size or date")
        // Otherwise it could be called like its symbol, see the toolbar.
        .accessibilityLabel("Filter")
        .accessibilityIdentifier("filter")
    }
}

/// Choices for which files count. All others are dimmed on the map.
struct FilterPickers: View {
    @Bindable var browser: Browser

    var body: some View {
        Picker("Filter by Size", selection: $browser.filter.minimumSize) {
            Text("Any Size").tag(Int64?.none)
            ForEach(FileFilter.sizes, id: \.self) { Text(FileFilter.title(ofSize: $0)).tag(Int64?.some($0)) }
        }
        Picker("Filter by Date", selection: $browser.filter.age) {
            Text("Any Date").tag(FileFilter.Age?.none)
            ForEach(FileFilter.ages, id: \.self) { Text($0.title).tag(FileFilter.Age?.some($0)) }
        }
    }
}

/// Reminds people below a list that not everything is in it, and how much is.
struct FilterNote: View {
    let browser: Browser

    var body: some View {
        if !browser.filter.isEmpty {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(browser.filter.title)
                        .fixedSize(horizontal: false, vertical: true)
                    if browser.picked != nil, let total = browser.legend?.total {
                        Text("\(total.files.asFileCount), \(total.bytes.asFileSize)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("filteredSize")
                    }
                }
                Spacer(minLength: 0)
                Button("Clear Filter", systemImage: "xmark.circle.fill") { browser.filter = FileFilter() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .explained(by: "Show all files")
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
            .padding([.horizontal, .bottom], 10)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("filterNote")
        }
    }
}

/// Takes the place of a list with nothing in it.
struct NoFilesView: View {
    let browser: Browser

    var body: some View {
        ContentUnavailableView {
            Label("No Files", systemImage: "square.dashed")
        } description: {
            if !browser.filter.isEmpty { Text("Nothing in this folder fits the filter.") }
        }
        // Takes up all the room, like a list, so that what's below stays where it is.
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
