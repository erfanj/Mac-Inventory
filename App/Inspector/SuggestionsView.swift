import AppKit
import InventoryCore
import SwiftUI

/// Things in the scan that someone can probably do without, each with a reason. Nothing happens to them until someone
/// decides that.
struct SuggestionsView: View {
    let browser: Browser
    let tree: FileTree

    @State private var open: Set<Suggestion.Kind> = []

    /// There can be hundreds of small ones.
    private static let itemLimit = 30

    var body: some View {
        if let suggestions = browser.suggestions {
            if suggestions.isEmpty {
                ContentUnavailableView {
                    Label("Nothing to Clean Up", systemImage: "checkmark.circle")
                } description: {
                    Text("There are no large caches, old builds or other things here that you can probably do without.")
                }
            } else {
                ScrollingRows { rows(suggestions) }
                    .accessibilityIdentifier("suggestions")
            }
        } else {
            Spacer()
        }
    }

    @ViewBuilder
    private func rows(_ suggestions: [Suggestion]) -> some View {
        let comeBack = suggestions.filter(\.kind.comesBack)
        let others = suggestions.filter { !$0.kind.comesBack }
        if !comeBack.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(comeBack.reduce(0) { $0 + $1.bytes }.asFileSize)
                    .font(.title2.bold())
                    .monospacedDigit()
                    .accessibilityIdentifier("suggestedSize")
                Text("that you can probably do without. Nothing goes to the Trash until you decide.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            ForEach(comeBack) { row($0) }
        }
        if !others.isEmpty {
            Text("Worth a Look")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 8)
                .padding(.top, comeBack.isEmpty ? 0 : 14)
                .padding(.bottom, 4)
            ForEach(others) { row($0) }
        }
    }

    @ViewBuilder
    private func row(_ suggestion: Suggestion) -> some View {
        // A single item that's called like the suggestion doesn't need a row of its own.
        let hasItems = suggestion.kind != .trash && suggestion.kind != .docker
        let isOpen = open.contains(suggestion.kind)
        SuggestionRow(browser: browser, tree: tree, suggestion: suggestion, isOpen: hasItems ? isOpen : nil) {
            withAnimation(.snappy(duration: 0.2)) { open.formSymmetricDifference([suggestion.kind]) }
        }
        if hasItems, isOpen {
            // If there's only one more, its name takes up no more room than saying so.
            let isCut = suggestion.items.count > Self.itemLimit + 1
            ForEach(isCut ? suggestion.items.prefix(Self.itemLimit) : suggestion.items[...]) { item in
                SuggestedItemRow(browser: browser, tree: tree, kind: suggestion.kind, item: item)
            }
            if isCut {
                Text("and \((suggestion.items.count - Self.itemLimit).formatted()) smaller ones")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
                    .padding(.vertical, 4)
            }
        }
    }
}

private struct SuggestionRow: View {
    let browser: Browser
    let tree: FileTree
    let suggestion: Suggestion
    /// Whether its items are shown. Nil if there's nothing to show.
    let isOpen: Bool?
    let toggle: () -> Void

    /// Whether this belongs to an app that isn't there any more.
    @State private var isLeftBehind = false

    var body: some View {
        let kind = suggestion.kind
        // Edits leave numbers as they are, but the suggestions are only brought up to date a moment later.
        let ids = suggestion.items.map(\.id).filter { !tree[$0].flags.contains(.removed) }
        HStack(alignment: .top, spacing: 0) {
            Button(action: toggle) {
                Image(systemName: "chevron.forward")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen == true ? 90 : 0))
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen == true ? "Hide items of \(kind.title)" : "Show items of \(kind.title)")
            .opacity(isOpen == nil ? 0 : 1)
            .disabled(isOpen == nil)
            .accessibilityHidden(isOpen == nil)

            VStack(alignment: .leading, spacing: 5) {
                Button {
                    browser.reveal(ids)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(kind.title)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Text(suggestion.bytes.asFileSize)
                                .monospacedDigit()
                                .fixedSize()
                        }
                        Text(explanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .explained(by: "Show on the map")
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("suggestion-\(kind.rawValue)")

                buttons(for: ids)
            }
        }
        .padding(.vertical, 7)
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .hoverBackground(isOn: !ids.isEmpty && browser.selectedItems == ids)
        .contextMenu { if canMoveToTrash { ItemMenu(browser: browser, items: ids) } }
        .task {
            guard let app, !tree.isSaved else { return }
            isLeftBehind = await inBackground { app.url == nil }
        }
    }

    /// The app that knows how to delete some of it.
    private var app: SystemPlace? {
        switch suggestion.kind {
        case .docker: .docker
        case .simulators: .xcode
        default: nil
        }
    }

    private var canMoveToTrash: Bool { suggestion.kind.canMoveToTrash || isLeftBehind }

    private var explanation: String {
        switch suggestion.kind {
        case .docker where isLeftBehind:
            "Holds all images, containers and volumes of Docker Desktop, which isn’t on this Mac any more."
        case .simulators where isLeftBehind: "Nothing can use them any more, because Xcode isn’t on this Mac."
        default: suggestion.kind.explanation
        }
    }

    @ViewBuilder
    private func buttons(for ids: [NodeID]) -> some View {
        if !tree.isSaved {
            HStack(spacing: 6) {
                if canMoveToTrash {
                    if ids.allSatisfy(browser.isCollected) {
                        Button("Collected", systemImage: "checkmark") { browser.removeFromCollected(ids) }
                            .explained(by: "Take these out of the collected items again")
                            .accessibilityLabel("Remove \(suggestion.kind.title) from Collected")
                            .accessibilityIdentifier("collect-\(suggestion.kind.rawValue)")
                    } else {
                        Button("Collect", systemImage: "tray.and.arrow.down") { browser.collect(ids) }
                            .disabled(!browser.isAvailable(.collect, for: ids))
                            .explained(by: "Put these aside, to move them to the Trash together")
                            .accessibilityLabel("Collect \(suggestion.kind.title)")
                            .accessibilityIdentifier("collect-\(suggestion.kind.rawValue)")
                    }
                }
                switch suggestion.kind {
                case .deviceBackups:
                    Button("Manage Backups…", action: SystemPlace.storageSettings.open)
                        .explained(by: "Open the storage settings, where backups are listed under “iOS Files”")
                case .docker where !isLeftBehind: Button("Open Docker", action: SystemPlace.docker.open)
                case .simulators where !isLeftBehind:
                    Button("Open Xcode", action: SystemPlace.xcode.open)
                        .explained(
                            by: "Delete them in Device Hub, or in the window Devices and Simulators of older versions")
                case .trash: Button("Open Trash", action: SystemPlace.trash.open)
                default: EmptyView()
                }
            }
            .controlSize(.small)
            .lineLimit(1)
        }
    }
}

private struct SuggestedItemRow: View {
    let browser: Browser
    let tree: FileTree
    let kind: Suggestion.Kind
    let item: Suggestion.Item

    /// What people call it, if there's something better than the name of a folder.
    @State private var name: String?

    var body: some View {
        // Edits leave numbers as they are, but the list is only brought up to date a moment later.
        if !tree[item.id].flags.contains(.removed) {
            Button {
                browser.select(item.id)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(name ?? tree.title(of: item))
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        if browser.isCollected(item.id) {
                            Image(systemName: "checkmark")
                                .imageScale(.small)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Collected")
                        }
                        Text(item.bytes.asFileSize)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    if let lastUse = item.lastUse {
                        let date = Date(timeIntervalSince1970: TimeInterval(lastUse))
                        Text("Last changed \(date.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .font(.callout)
                .padding(.vertical, 4)
                .padding(.leading, 20)
                .padding(.trailing, 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .hoverBackground(isOn: browser.selectedItems.contains(item.id))
            .contextMenu { ItemMenu(browser: browser, items: [item.id]) }
            .explained(by: tree.path(of: item.id))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("suggestedItem")
            .task(id: item.id) {
                guard !tree.isSaved else { return }
                let (kind, path) = (kind, tree.path(of: item.owner))
                name = await inBackground { SuggestedName.find(for: kind, at: path) }
            }
        }
    }
}

/// Finds out what people call something that only has a number or the identifier of an app.
private enum SuggestedName {
    private struct Simulator: Decodable {
        let name: String
        let runtime: String?
    }

    private struct Backup: Decodable {
        let name: String?
        let model: String?

        enum CodingKeys: String, CodingKey {
            case name = "Device Name"
            case model = "Product Name"
        }
    }

    /// Asks the disk, which can take a while.
    static func find(for kind: Suggestion.Kind, at path: String) -> String? {
        let folder = URL(filePath: path, directoryHint: .isDirectory)
        switch kind {
        case .appCaches:
            let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: folder.lastPathComponent)
            return app.map { FileManager.default.displayName(atPath: $0.filePath) }
                .map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 }
        case .simulators:
            guard let simulator = read(Simulator.self, from: folder.appending(path: "device.plist")) else { return nil }
            // For example "com.apple.CoreSimulator.SimRuntime.iOS-26-1".
            let parts = simulator.runtime?.split(separator: ".").last?.split(separator: "-") ?? []
            guard let system = parts.first else { return simulator.name }
            return "\(simulator.name) (\(system) \(parts.dropFirst().joined(separator: ".")))"
        case .deviceBackups:
            guard let backup = read(Backup.self, from: folder.appending(path: "Info.plist")) else { return nil }
            return backup.name ?? backup.model
        default: return nil
        }
    }

    private static func read<Value: Decodable>(_ type: Value.Type, from file: URL) -> Value? {
        (try? Data(contentsOf: file)).flatMap { try? PropertyListDecoder().decode(type, from: $0) }
    }
}
