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
                browser.open(anyOf: urls)
                return !urls.isEmpty
            } isTargeted: {
                isDropTarget = $0
            }
            .onOpenURL { browser.open(anyOf: [$0]) }
            // A window that shows something, or is about to, leaves what's opened in Finder to another window.
            .handlesExternalEvents(preferring: takesPlaces ? ["*"] : [], allowing: takesPlaces ? ["*"] : [])
            .task {
                #if DEBUG
                if SelfTest.start(with: browser) { return }
                #endif
                if let place = LaunchArguments.takePlace() { browser.open(anyOf: [place]) }
            }
            .onChange(of: undoManager, initial: true) { browser.undoManager = undoManager }
            .onDisappear { browser.close() }
            .focusedSceneValue(browser)
            .quickLookPreview($browser.previewURL, in: browser.previewURLs)
            .modifier(TrashDialog(browser: browser))
            .alert(browser.problem?.title ?? "", isPresented: hasProblem, presenting: browser.problem) { problem in
                if let folder = problem.outdatedFolder {
                    Button("Scan Again") { browser.rescanFolder(atPath: folder) }
                    Button("Cancel", role: .cancel) {}
                } else if !problem.filesForFinder.isEmpty {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(problem.filesForFinder) }
                    Button("OK", role: .cancel) {}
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

    private var takesPlaces: Bool { isFree && !browser.isOpening }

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
/// It also takes a saved scan.
@MainActor
private enum LaunchArguments {
    private static var place: URL? = {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--scan"), flag + 1 < arguments.count else { return nil }
        return URL(filePath: (arguments[flag + 1] as NSString).expandingTildeInPath)
    }()

    /// Only the first window gets it.
    static func takePlace() -> URL? {
        defer { place = nil }
        return place
    }
}
