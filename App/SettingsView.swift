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
                Text("Without it, macOS hides folders such as Mail and Messages, so their size is missing.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize()
        .onAppear { hasFullDiskAccess = FullDiskAccess.isGranted }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasFullDiskAccess = FullDiskAccess.isGranted
        }
    }
}
