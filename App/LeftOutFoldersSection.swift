import AppKit
import InventoryCore
import SwiftUI

/// The folders that scans don't look into, in a list like the one that System Settings has for Spotlight.
struct LeftOutFoldersSection: View {
    @State private var folders = ScanSettings.leftOutFolders
    @State private var selection: Set<String> = []

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                List(selection: $selection) {
                    ForEach(folders, id: \.self) { path in
                        Label((path as NSString).abbreviatingWithTildeInPath, systemImage: "folder")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .explained(by: path)
                    }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                // The form around it has none.
                .scrollIndicators(.automatic)
                .frame(height: 110)
                .onDeleteCommand(perform: remove)
                .accessibilityIdentifier("leftOutFolders")
                .accessibilityLabel("Left-Out Folders")
                HStack(spacing: 10) {
                    Button("Add…", action: add)
                    Button("Remove", action: remove)
                        .disabled(selection.isEmpty)
                }
            }
        } header: {
            Text("Leave Out of Scans")
        } footer: {
            Explanation(
                "Scans list these folders, but don’t look into them. That’s useful for a mounted backup or for virtual "
                    + "machines, for example. It applies from the next scan on.")
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Choose folders that scans should leave out."
        panel.prompt = "Leave Out"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task {
            // Scans compare paths, so there has to be only one way to write them. Finding it can take a while.
            let paths = await inBackground { urls.map { DiskScanner.canonicalPath($0.filePath) } }
            save(Set(folders).union(paths))
            selection = Set(paths)
        }
    }

    private func remove() {
        save(Set(folders).subtracting(selection))
        selection = []
    }

    private func save(_ new: Set<String>) {
        folders = new.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        ScanSettings.leftOutFolders = folders
    }
}
