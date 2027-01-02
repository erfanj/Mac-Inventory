import SwiftUI

/// What people have to do in System Settings to allow Full Disk Access since macOS 27.3. Before, that was one switch. Now
/// it's more than anyone remembers, so this stays in front of System Settings until people close that or come back.
struct AccessGuide: View {
    let close: () -> Void

    static var isNeeded: Bool {
        #if DEBUG
        // GitHub's Macs don't have that version yet.
        if UserDefaults.standard.bool(forKey: "showsAccessGuide") { return true }
        #endif
        if #available(macOS 27.3, *) { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            step(1, "Under **Privacy & Security**, click **Full Disk Access**.")
            step(2, "Turn on **Mac Inventory**. If it isn’t on the list, click **+** and choose it\(Self.place).")
            step(3, "Click **Bypass System Protections**, and then **OK** next to each warning.")
            step(4, "Click **Turn On Full Disk Access**, and enter your password.")
            step(5, "If your Mac quits Mac Inventory, open it again.")
            Text("The warnings say what apps could do with this. With Mac Inventory, nothing ever leaves your Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
        ) { notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == "com.apple.systempreferences" { close() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in close() }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "\(number).circle.fill")
                .foregroundStyle(.tint)
                .accessibilityLabel("Step \(number)")
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }

    /// Where people find the app. If it's still where it was downloaded to, macOS runs it from a hidden folder.
    private static var place: String {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().filePath
        return folder.contains("/AppTranslocation/") ? "" : " in “\(FileManager.default.displayName(atPath: folder))”"
    }
}

extension AccessGuide {
    private static let panel: NSPanel = {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered,
            defer: true)
        panel.title = "Allow Full Disk Access"
        panel.isFloatingPanel = true
        // While people need it, they are in another app, and maybe in another space.
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: AccessGuide { [weak panel] in panel?.close() })
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        return panel
    }()

    /// Shows it in the corner of the screen, where System Settings doesn't open by itself.
    static func show() {
        if !panel.isVisible, let area = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - panel.frame.width - 16, y: area.maxY - 16))
        }
        panel.orderFrontRegardless()
    }
}
