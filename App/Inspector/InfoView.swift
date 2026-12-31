import InventoryCore
import SwiftUI

/// Details about one item.
struct InfoView: View {
    let browser: Browser
    let tree: FileTree
    let id: NodeID

    private enum Reclaimable: Equatable {
        case measuring, unknown
        case bytes(Int64)
    }

    @State private var reclaimable = Reclaimable.unknown

    var body: some View {
        let node = tree[id]
        Form {
            Section {
                HStack(spacing: 12) {
                    FileIcon(id: id, tree: tree, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(id == .root ? browser.target?.name ?? "" : tree.name(of: id))
                            .font(.headline)
                            .lineLimit(3)
                            .textSelection(.enabled)
                        Text(tree.kind(of: id).name)
                            .foregroundStyle(.secondary)
                    }
                }
                if let note = note(about: node) {
                    Label(note, systemImage: "info.circle")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                LabeledContent("Size on disk", value: node.allocated.asFileSize)
                if !node.flags.contains(.synthetic) {
                    LabeledContent("Size of contents", value: node.logical.asFileSize)
                    reclaimableRow(node)
                    if node.isDirectory {
                        LabeledContent("Files", value: Int(node.fileCount).formatted())
                    }
                    if node.modified > 0 {
                        let date = Date(timeIntervalSince1970: TimeInterval(node.modified))
                        LabeledContent(
                            node.isDirectory ? "Newest file" : "Modified",
                            value: date.formatted(date: .abbreviated, time: .omitted)
                        )
                        .help(date.formatted(date: .complete, time: .shortened))
                    }
                }
            }

            if !node.flags.contains(.synthetic) {
                Section("Where") {
                    Text(tree.path(of: id))
                        .font(.callout)
                        .textSelection(.enabled)
                }
                Section {
                    ForEach([ItemAction.quickLook, .showInFinder, .copyPath, .moveToTrash]) { action in
                        Button {
                            browser.perform(action, on: id)
                        } label: {
                            Label(action.title, systemImage: action.symbol)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .disabled(!browser.isAvailable(action, for: id))
                    }
                }
                // A borderless button in a form has a grey title, as if it couldn't be used.
                .buttonStyle(.plain)
                .labelStyle(AlignedLabelStyle())
            }

            if id == .root, let duration = browser.scanDuration {
                Section("Scan") {
                    let format = Duration.UnitsFormatStyle.units(
                        allowed: [.minutes, .seconds], fractionalPart: .show(length: 1))
                    LabeledContent("Time needed", value: duration.formatted(format))
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .task(id: Subject(id: id, revision: browser.revision)) { await measure() }
    }

    /// What to measure again when it changes.
    private struct Subject: Hashable {
        let id: NodeID
        let revision: Int
    }

    private func measure() async {
        let node = tree[id]
        guard node.allocated > 0, !node.flags.contains(.synthetic) else {
            reclaimable = .unknown
            return
        }
        reclaimable = .measuring
        let (tree, id, revision) = (tree, id, browser.revision)
        let bytes = await inBackground { ReclaimableSpace.measure(id, in: tree) }
        guard !Task.isCancelled else { return }
        reclaimable = bytes.map(Reclaimable.bytes) ?? .unknown
        browser.reclaimable = bytes.map { (id, revision, $0) }
    }

    /// Only shown if deleting the item frees less than its size.
    @ViewBuilder
    private func reclaimableRow(_ node: FileTree.Node) -> some View {
        switch reclaimable {
        case .bytes(let bytes) where !bytes.isNearlyAll(of: node.allocated):
            LabeledContent("Freed by deleting", value: "at least \(bytes.asFileSize)")
                .help(
                    "The rest is shared with copies, snapshots or other names of the same files. It stays on disk "
                        + "until all of them are gone.")
        case .measuring where node.fileCount > 1000:
            LabeledContent("Freed by deleting") { ProgressView().controlSize(.small) }
        default:
            EmptyView()
        }
    }

    private func note(about node: FileTree.Node) -> String? {
        if node.flags.contains(.synthetic) {
            return tree.kind(of: id).isFreeSpace
                ? "Space that nothing uses."
                : "Used space that isn’t in any file found by the scan. This includes other parts of macOS, local "
                    + "Time Machine snapshots, purgeable files, and folders that can’t be read."
        }
        if node.flags.contains(.mountPoint) { return "This is another disk. It isn’t part of this scan." }
        if node.flags.contains(.unreadable) { return "This folder couldn’t be read, so its size isn’t complete." }
        if node.flags.contains(.cloudOnly) { return "Its contents are in the cloud. They take up no space on this Mac." }
        if node.flags.contains(.hardLink) {
            return "This is another name for a file that’s already counted elsewhere. It takes up no space of its own."
        }
        if node.flags.contains(.severalNames) {
            return "This file has more than one name. Its space only becomes free when all of them are deleted."
        }
        if node.flags.contains(.systemProtected) { return "macOS protects this item. It can’t be deleted." }
        return nil
    }
}
