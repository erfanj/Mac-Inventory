import SwiftUI

struct SettingsView: View {
    @AppStorage("confirmsTrash") private var confirmsTrash = true
    @State private var hasFullDiskAccess = true

    var body: some View {
        Form {
            Section {
                Toggle("Ask before moving items to the Trash", isOn: $confirmsTrash)
            }
            LeftOutFoldersSection()
            Section {
                LabeledContent("Full Disk Access") {
                    HStack {
                        Label(
                            hasFullDiskAccess ? "On" : "Off",
                            systemImage: hasFullDiskAccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        Button("Open System Settings…", action: FullDiskAccess.openSettings)
                    }
                }
            } footer: {
                Explanation("Without it, macOS hides folders such as Mail and Messages, so their size is missing.")
            }
        }
        .formStyle(.grouped)
        // Everything fits. But since macOS 26, the window is a fraction of a point too low for it on Retina displays, and
        // that's enough for a scroll bar.
        .scrollIndicators(.never)
        .frame(width: 480)
        .fixedSize()
        .onAppear { hasFullDiskAccess = FullDiskAccess.isGranted }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasFullDiskAccess = FullDiskAccess.isGranted
        }
    }
}
