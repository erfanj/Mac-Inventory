import InventoryCore
import SwiftUI

/// Details about one item.
struct InfoView: View {
    let browser: Browser
    let tree: FileTree
    let id: NodeID

    @State private var measurement = Measurement()
    /// The item that should be measured although it has a lot of files.
    @State private var wanted: NodeID?
    /// Of the disk. Only known once someone has looked at the hidden space.
    @State private var snapshots: [Snapshot] = []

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
                if node.flags.contains(.leftOut), !tree.isSaved {
                    SettingsLink { Text("Open Settings…") }
                }
                if tree.isInTrash(id) { Button("Open Trash", action: SystemPlace.trash.open) }
            }

            Section {
                if let comparison = browser.comparison, !node.flags.contains(.synthetic),
                    let change = browser.coloring.remark(on: id, in: tree, metric: browser.options.metric)
                {
                    LabeledContent("Change", value: change)
                        .explained(by: "Since \(comparison.date.formatted(date: .long, time: .shortened))")
                }
                let isKnown = tree.reasonForUnknownSize(of: id) == nil
                LabeledContent("Size on disk", value: isKnown ? node.allocated.asFileSize : "Not known")
                if isKnown, !node.flags.contains(.synthetic) {
                    LabeledContent("Size of contents", value: node.logical.asFileSize)
                    if !tree.isSaved {
                        ReclaimableRow(measurement: measurement, size: node.allocated, isWanted: isWanted)
                    }
                    if node.isDirectory {
                        LabeledContent("Files", value: Int(node.fileCount).formatted())
                    }
                    if let date = tree.modificationDate(of: id) {
                        LabeledContent(
                            node.isDirectory ? "Newest file" : "Modified",
                            value: date.formatted(date: .abbreviated, time: .omitted)
                        )
                        .explained(by: date.formatted(date: .complete, time: .shortened))
                    }
                }
            }

            if isHiddenSpace, let target = browser.target { HiddenSpaceSections(target: target, snapshots: snapshots) }

            if !node.flags.contains(.synthetic) {
                Section("Where") {
                    Text(tree.path(of: id))
                        .font(.callout)
                        .textSelection(.enabled)
                }
                ActionSection(browser: browser, items: [id])
            }

            if id == .root, let date = browser.target?.date {
                Section("Scan") {
                    LabeledContent("Date", value: date.formatted(date: .abbreviated, time: .shortened))
                    if let duration = browser.scanDuration {
                        let format = Duration.UnitsFormatStyle.units(
                            allowed: [.minutes, .seconds], fractionalPart: .show(length: 1))
                        LabeledContent("Time needed", value: duration.formatted(format))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .task(id: Measurement.Subject(items: [id], revision: browser.revision, isWanted: wanted == id)) {
            let items = node.flags.contains(.synthetic) || tree.isSaved ? [] : [id]
            await measurement.measure(items, in: tree, with: browser.reclaimableSpace, isWanted: wanted == id)
        }
        // When the tree has changed, the disk may have as well.
        .task(id: isHiddenSpace ? browser.revision : nil) {
            guard isHiddenSpace, let target = browser.target else { return }
            // The startup disk has one part for macOS, and another one where all files are.
            let path = target.isStartupDisk ? "/System/Volumes/Data" : target.url.filePath
            snapshots = await inBackground { Snapshot.all(onDiskOf: path) ?? [] }
        }
    }

    /// Whether this is the space that isn't in any file, on a disk that can still be asked about it.
    private var isHiddenSpace: Bool {
        tree[id].flags.contains(.synthetic) && !tree.kind(of: id).isFreeSpace && !tree.isSaved
    }

    private var isWanted: Binding<Bool> {
        Binding { wanted == id } set: { wanted = $0 ? id : nil }
    }

    private func note(about node: FileTree.Node) -> String? {
        let kind = node.isDirectory ? "folder" : "file"
        if node.flags.contains(.synthetic) { return tree.kind(of: id).isFreeSpace ? "Space that nothing uses." : hiddenSpace }
        if node.flags.contains(.mountPoint) { return "This is another disk. It isn’t part of this scan." }
        if node.flags.contains(.leftOut) {
            return tree.isSaved ? "This folder was left out of the scan." : "Scans leave this folder out. You can change that."
        }
        if node.flags.contains(.unreadable) { return "This folder couldn’t be read, so its size isn’t complete." }
        if node.flags.contains(.trash) { return "What’s in here was thrown away. It takes up space until you empty the Trash." }
        if tree.isInTrash(id) { return "This is in the Trash already. It takes up space until you empty the Trash." }
        if node.flags.contains(.cloudOnly) { return "Its contents are in the cloud. They take up no space on this Mac." }
        if node.flags.contains(.hardLink) {
            return "This is another name for a \(kind) that’s already counted elsewhere. It takes up no space of its own."
        }
        if node.flags.contains(.severalNames) {
            return "This \(kind) has more than one name. Its space only becomes free when all of them are deleted."
        }
        if node.flags.contains(.systemProtected) { return "macOS protects this item. It can’t be deleted." }
        if id != .root, let obstacle = tree.trashObstacle { return obstacle }
        if node.flags.contains(.essential), id != .root {
            return "Your Mac or an app needs this folder, so it has to stay. What’s inside can go."
        }
        return nil
    }

    private var hiddenSpace: String {
        let start = "Used space that isn’t in any file found by the scan. "
        if tree.isOnServer { return start + "Most of it is probably in other folders on the server." }
        let others = browser.target?.isStartupDisk == true
            ? "other parts of macOS, Time Machine snapshots, purgeable files" : "other volumes on the same disk, snapshots"
        return start + "This includes \(others), and folders that can’t be read or are left out."
    }
}

extension FileTree {
    /// Why nothing on this disk can be moved to the Trash, if that's so.
    fileprivate var trashObstacle: String? {
        if isSaved { return nil }
        if isOnServer { return "Servers don’t have a Trash. In Finder, you can delete things there for good." }
        return isOnReadOnlyDisk ? "This disk can only be read, so nothing on it can be deleted." : nil
    }
}

/// Tells more about the space that isn't in any file, and where people can do something about it.
private struct HiddenSpaceSections: View {
    let target: Browser.Target
    let snapshots: [Snapshot]

    var body: some View {
        let purgeable = target.space.map { $0.available - $0.free } ?? 0
        if purgeable > 0 || target.isStartupDisk {
            Section {
                if purgeable > 0 { LabeledContent("Purgeable", value: purgeable.asFileSize) }
                // They're about the startup disk.
                if target.isStartupDisk { Button("Open Storage Settings…", action: SystemPlace.storageSettings.open) }
            } footer: {
                if purgeable > 0 {
                    Explanation(
                        "macOS frees purgeable space by itself when it’s needed. It’s in snapshots, in caches, and in "
                            + "files that are in iCloud as well.")
                }
            }
        }
        if !snapshots.isEmpty {
            let kinds = Set(snapshots.map(\.kind))
            let kind = kinds.count == 1 ? kinds.first! : .other
            Section {
                LabeledContent(title(of: kind), value: snapshots.count.formatted())
                if kinds != [.other] {
                    Button("Open Time Machine Settings…", action: SystemPlace.timeMachineSettings.open)
                }
            } footer: {
                Explanation(explanation(of: kind))
            }
        }
    }

    private func title(of kind: Snapshot.Kind) -> String {
        switch kind {
        case .local: "Time Machine snapshots"
        case .backup: "Time Machine backups"
        case .other: "Snapshots"
        }
    }

    private func explanation(of kind: Snapshot.Kind) -> String {
        let purpose = "They show how the disk was at some time, and keep what was changed or deleted since then."
        return switch kind {
        // It doesn't always do that in time.
        case .local:
            "\(purpose) macOS deletes them after a day, or when it needs the space. Disk Utility can delete them sooner."
        case .backup:
            "Each of them has what was on your Mac at that time. Time Machine deletes the oldest ones when the disk is full."
        case .other: "\(purpose) Disk Utility can list and delete them."
        }
    }
}

/// Details about several items.
struct GroupInfoView: View {
    let browser: Browser
    let tree: FileTree
    let group: ItemGroup

    @State private var measurement = Measurement()
    /// The items that should be measured although they have a lot of files.
    @State private var wanted: ItemGroup?

    var body: some View {
        let count = browser.selectedItems.count
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(count.asItemCount)
                            .font(.headline)
                        Text("in \(group.folder == .root ? browser.target?.name ?? "" : tree.name(of: group.folder))")
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("selectedItems")
                if group.count < count { remark("Some are inside others. They only count once.") }
                if let obstacle = tree.trashObstacle { remark(obstacle) }
            }

            Section {
                LabeledContent("Size on disk", value: group.allocated.asFileSize)
                LabeledContent("Size of contents", value: group.logical.asFileSize)
                if !tree.isSaved {
                    ReclaimableRow(measurement: measurement, size: group.allocated, isWanted: isWanted)
                }
                LabeledContent("Files", value: group.fileCount.formatted())
            }

            ActionSection(browser: browser, items: browser.selectedItems)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .task(id: Measurement.Subject(items: group.items, revision: browser.revision, isWanted: wanted == group)) {
            let items = tree.isSaved ? [] : group.items
            await measurement.measure(items, in: tree, with: browser.reclaimableSpace, isWanted: wanted == group)
        }
    }

    private func remark(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var isWanted: Binding<Bool> {
        Binding { wanted == group } set: { wanted = $0 ? group : nil }
    }
}

/// What can be done with some items, as a list of buttons.
private struct ActionSection: View {
    let browser: Browser
    let items: [NodeID]

    var body: some View {
        let collect = browser.isAvailable(.uncollect, for: items) ? ItemAction.uncollect : .collect
        Section {
            ForEach([ItemAction.quickLook, .showInFinder, .copyPath, collect, .moveToTrash]) { action in
                Button {
                    browser.perform(action, on: items)
                } label: {
                    Label(action.title, systemImage: action.symbol)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .disabled(!browser.isAvailable(action, for: items))
            }
        }
        // A borderless button in a form has a grey title, as if it couldn't be used.
        .buttonStyle(.plain)
        .labelStyle(AlignedLabelStyle())
    }
}
