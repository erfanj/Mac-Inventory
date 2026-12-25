import InventoryCore
import OSLog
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
            .background(FrameMemory())
            .overlay { if isDropTarget { DropHint() } }
            .dropDestination(for: URL.self) { urls, _ in
                guard let folder = urls.first(where: \.isFolder) else { return false }
                browser.open(folder)
                return true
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
            .quickLookPreview($browser.previewURL)
            .modifier(TrashDialog(browser: browser))
            .alert(browser.problem?.title ?? "", isPresented: hasProblem, presenting: browser.problem) { _ in
                Button("OK") {}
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

/// Gives a window the size and position it had when the app was used last.
private struct FrameMemory: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Anchor() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            let before = "“\(window.frameAutosaveName)” \(window.frame), restorable: \(window.isRestorable)"  // TEMP
            if window.frameAutosaveName.isEmpty { window.setFrameAutosaveName("Main Window") }
            let after = "“\(window.frameAutosaveName)” \(window.frame)"  // TEMP
            let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "", category: "window")  // TEMP
            logger.debug("TEMP window \(before, privacy: .public) → \(after, privacy: .public)")
            Task {  // TEMP
                try? await Task.sleep(for: .seconds(1))
                let later = "“\(window.frameAutosaveName)” \(window.frame)"
                logger.debug("TEMP window later: \(later, privacy: .public)")
            }
        }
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

extension URL {
    fileprivate var isFolder: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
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
