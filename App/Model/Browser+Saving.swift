import AppKit
import InventoryCore
import UniformTypeIdentifiers

extension UTType {
    /// What macOS takes a saved scan for. That's the type in Info.plist, once macOS has read that.
    static let savedScan = UTType(filenameExtension: SavedScan.fileExtension) ?? .data
}

/// A file that's being written.
@MainActor
final class UnfinishedFile {
    let name: String
    let errand = Errand("Writing a file")
    var task: Task<Void, Never>?

    init(name: String) { self.name = name }
}

/// Keeping scans for later, opening them again, and exporting them for other programs.
extension Browser {
    /// Whether there's a complete scan.
    var canSave: Bool { tree != nil && !isPreview }

    private var scan: SavedScan? {
        guard canSave, let tree, let target else { return nil }
        return SavedScan(
            tree: tree,
            details: .init(name: target.name, date: target.date ?? .now, issues: issues, space: target.space))
    }

    func save() {
        guard let scan else { return }
        let panel = savePanel(for: .savedScan, scan)
        panel.message = "The file will have the names, sizes and dates of everything that was found, and nothing else."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        write(to: url) {
            try scan.write(to: url)
            RecentPlaces.add(url)
        }
    }

    func export(as format: ScanExport.Format) {
        guard let scan else { return }
        let panel = savePanel(for: format == .csv ? .commaSeparatedText : .json, scan)
        panel.message = format == .csv
            ? "Makes a table with a row for each file and folder, for Numbers, Excel and other programs."
            : "Makes a file with folders inside folders, for scripts and other programs."
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        write(to: url) { try ScanExport.write(scan, as: format, to: url, marksEncoding: true) }
    }

    private func savePanel(for type: UTType, _ scan: SavedScan) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let date = scan.details.date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        // Slashes and colons mean something else in paths, and a dot at the start hides a file.
        let name = scan.details.name.map { "/:".contains($0) ? "-" : $0 }.drop { $0 == "." }
        panel.nameFieldStringValue = "\(String(name.prefix(100))) \(date)"
        return panel
    }

    func chooseSavedScan() {
        if let file = chooseFile("Choose a saved scan.", prompt: "Open") { open(anyOf: [file]) }
    }

    func chooseEarlierScan() {
        let message = "Choose a scan that was saved earlier. The map then shows what has changed since."
        if let file = chooseFile(message, prompt: "Compare") { compare(with: file) }
    }

    private func chooseFile(_ message: String, prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.savedScan]
        panel.message = message
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}
