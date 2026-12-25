import SwiftUI

/// Where everything begins: pick a disk or a folder.
struct StartView: View {
    let browser: Browser

    @State private var volumes: [Volume] = []
    @State private var recentFolders: [URL] = []
    @State private var hasFullDiskAccess = true

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 96, height: 96)
                        .accessibilityHidden(true)
                    Text("What’s taking up space?")
                        .font(.largeTitle.bold())
                    Text("Choose a disk or folder to see everything on it at a glance.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                if !hasFullDiskAccess { FullDiskAccessHint() }

                VStack(spacing: 12) {
                    ForEach(volumes) { volume in
                        VolumeCard(volume: volume) { browser.open(volume.url) }
                    }
                }

                VStack(spacing: 14) {
                    HStack(spacing: 12) {
                        Button("Home Folder", systemImage: "house") {
                            browser.open(FileManager.default.homeDirectoryForCurrentUser)
                        }
                        Button("Choose Folder…", systemImage: "folder", action: browser.chooseFolder)
                    }
                    .controlSize(.large)
                    Text("Or drop a folder anywhere in this window.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if !recentFolders.isEmpty { recents }
            }
            .frame(maxWidth: 600)
            .padding(40)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("Mac Inventory")
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .task { await refresh() }
        .refreshes(on: NSWorkspace.didMountNotification, refresh)
        .refreshes(on: NSWorkspace.didUnmountNotification, refresh)
        .refreshes(on: NSWorkspace.didRenameVolumeNotification, refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent")
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
            ForEach(recentFolders, id: \.self) { folder in
                Button {
                    browser.open(folder)
                } label: {
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: folder.filePath))
                            .resizable()
                            .frame(width: 20, height: 20)
                        Text(FileManager.default.displayName(atPath: folder.filePath))
                        Spacer(minLength: 20)
                        Text((folder.filePath as NSString).abbreviatingWithTildeInPath)
                            .foregroundStyle(.secondary)
                            .truncationMode(.middle)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .hoverBackground()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func refresh() async {
        // A network volume that doesn't answer can make this take a while.
        (volumes, recentFolders, hasFullDiskAccess) = await inBackground {
            (Volume.mounted(), RecentFolders.all, FullDiskAccess.isGranted)
        }
        // Gets this ready before the first scan.
        _ = TreemapNSView.renderer
    }
}

private struct VolumeCard: View {
    let volume: Volume
    let scan: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: volume.url.filePath))
                .resizable()
                .frame(width: 52, height: 52)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                Text(volume.name)
                    .font(.headline)
                    .lineLimit(1)
                CapacityBar(fraction: Double(volume.capacity - volume.available) / Double(volume.capacity))
                Text("\(volume.available.asFileSize) available of \(volume.capacity.asFileSize)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Group {
                if volume.isStartupVolume {
                    Button("Scan", action: scan).prominentButton().keyboardShortcut(.defaultAction)
                } else {
                    Button("Scan", action: scan)
                }
            }
            .controlSize(.large)
            .accessibilityLabel("Scan \(volume.name)")
        }
        .padding(16)
        .background(.background.secondary, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.separator, lineWidth: 0.5) }
        .accessibilityElement(children: .contain)
    }
}

private struct CapacityBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(fraction > 0.9 ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                        .frame(width: max(8, geometry.size.width * min(max(fraction, 0), 1)))
                }
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel("Used")
        .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
    }
}

private struct FullDiskAccessHint: View {
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "lock.shield")
                .font(.title)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Allow Full Disk Access for complete results")
                    .font(.headline)
                Text(
                    "macOS hides folders such as Mail and Messages from apps, and asks about many others one by one. "
                        + "Turn on Mac Inventory in System Settings, then come back. Nothing ever leaves your Mac."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Button("Open Settings…", action: FullDiskAccess.openSettings)
        }
        .padding(16)
        .background(.orange.opacity(0.1), in: .rect(cornerRadius: 18))
    }
}

extension View {
    /// Runs an action whenever a disk is connected, removed or renamed.
    fileprivate func refreshes(
        on name: Notification.Name, _ action: @escaping @MainActor () async -> Void
    ) -> some View {
        onReceive(NSWorkspace.shared.notificationCenter.publisher(for: name)) { _ in Task { await action() } }
    }
}
