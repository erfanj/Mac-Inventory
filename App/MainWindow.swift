import InventoryCore
import QuickLook
import SwiftUI

/// A window. Shows the start screen until something is being scanned.
struct MainWindow: View {
    @State private var browser = Browser()
    @State private var isDropTarget = false
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        contents
            .frame(minWidth: 860, minHeight: 540)
            .overlay { if isDropTarget { DropHint() } }
            .dropDestination(for: URL.self) { urls, _ in
                browser.open(firstFolderIn: urls)
                return !urls.isEmpty
            } isTargeted: {
                isDropTarget = $0
            }
            .onOpenURL { browser.open($0) }
            // A window that already shows something leaves folders opened in Finder to a new window.
            .handlesExternalEvents(preferring: isFree ? ["*"] : [], allowing: isFree ? ["*"] : [])
            .task { if let folder = LaunchArguments.takeFolder() { browser.open(folder) } }
            .onChange(of: undoManager, initial: true) { browser.undoManager = undoManager }
            .onDisappear { browser.close() }
            .focusedSceneValue(browser)
            .quickLookPreview($browser.previewURL, in: browser.previewURLs)
            .modifier(TrashDialog(browser: browser))
            .alert(browser.problem?.title ?? "", isPresented: hasProblem, presenting: browser.problem) { problem in
                if let folder = problem.outdatedFolder {
                    Button("Scan Again") { browser.rescanFolder(atPath: folder) }
                    Button("Cancel", role: .cancel) {}
                } else if problem.needsFullDiskAccess {
                    Button("Open Settings…", action: FullDiskAccess.openSettings)
                    Button("OK", role: .cancel) {}
                } else {
                    Button("OK") {}
                }
            } message: { problem in
                Text(problem.message)
            }
    }

    @ViewBuilder
    private var contents: some View {
        if isFree { StartView(browser: browser) } else { BrowserView(browser: browser) }
    }

    private var isFree: Bool { browser.target == nil }

    private var hasProblem: Binding<Bool> {
        Binding { browser.problem != nil } set: { if !$0 { browser.problem = nil } }
    }
}

private struct DropHint: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .strokeBorder(.tint, lineWidth: 3)
            .background(.tint.opacity(0.08), in: .rect(cornerRadius: 14))
            .padding(6)
            .allowsHitTesting(false)
    }
}

/// `--scan <folder>` starts with a scan, for example:
/// `open -a "Mac Inventory" --args --scan ~/Movies`
@MainActor
private enum LaunchArguments {
    private static var folder: URL? = {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--scan"), flag + 1 < arguments.count else { return nil }
        let path = (arguments[flag + 1] as NSString).expandingTildeInPath
        return URL(filePath: path, directoryHint: .isDirectory)
    }()

    /// Only the first window gets the folder.
    static func takeFolder() -> URL? {
        defer { folder = nil }
        return folder
    }
}
