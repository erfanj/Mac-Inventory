import InventoryCore
import SwiftUI

/// Where everything begins: pick a disk or a folder.
struct StartView: View {
    let browser: Browser

    @State private var volumes = Inquiry { (place: URL) in place.isInstaller ? nil : Volume(url: place) }
    @State private var recentPlaces = Inquiry { (path: String) in RecentPlaces.Item(path: path) }
    @State private var hasFullDiskAccess = true
    @AppStorage("hidesAccessHint") private var hidesAccessHint = false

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
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose a disk or folder to see everything on it at a glance.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                if !hasFullDiskAccess, !hidesAccessHint { FullDiskAccessHint { hidesAccessHint = true } }

                VStack(spacing: 12) {
                    ForEach(volumes.answers) { volume in
                        VolumeCard(volume: volume) { browser.open(volume) }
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

                if !recentPlaces.answers.isEmpty { recents }
            }
            .frame(maxWidth: 600)
            .padding(40)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("Mac Inventory")
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .task {
            refresh()
            // Gets this ready before the first scan, but not before the disks are there.
            try? await Task.sleep(for: .milliseconds(200))
            _ = TreemapNSView.renderer
        }
        .refreshes(on: NSWorkspace.didMountNotification, refresh)
        .refreshes(on: NSWorkspace.didUnmountNotification, refresh)
        .refreshes(on: NSWorkspace.didRenameVolumeNotification, refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 10)
            ForEach(recentPlaces.answers) { place in
                Button {
                    browser.open(anyOf: [place.url])
                } label: {
                    HStack(spacing: 10) {
                        FileIcon(url: place.url, size: 20)
                        Text(place.name)
                        Spacer(minLength: 20)
                        Text((place.url.filePath as NSString).abbreviatingWithTildeInPath)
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
                .shownInFull(place.url.filePath)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func refresh() {
        volumes.ask(about: Volume.visibleMountPoints())
        recentPlaces.ask(about: RecentPlaces.paths)
        Task {
            hasFullDiskAccess = await inBackground { FullDiskAccess.isGranted }
            // Whoever has allowed it wants to know when it's gone.
            if hasFullDiskAccess { hidesAccessHint = false }
        }
    }
}

private struct VolumeCard: View {
    let volume: Volume
    let scan: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            FileIcon(url: volume.url, size: 52)
            VStack(alignment: .leading, spacing: 7) {
                Text(volume.name)
                    .font(.headline)
                    .lineLimit(1)
                let space = volume.space
                CapacityBar(fraction: Double(space.capacity - space.available) / Double(space.capacity))
                Text("\(space.available.asFileSize) available of \(space.capacity.asFileSize)")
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
        // The text below it says the same.
        .accessibilityHidden(true)
    }
}

private struct FullDiskAccessHint: View {
    let hide: () -> Void

    private var explanation: String {
        let isUpdate = FullDiskAccess.isAfterUpdate
        let reason =
            isUpdate
            ? "macOS forgets this with each new version."
            : "macOS hides folders such as Mail and Messages from apps, and asks about many others one by one."
        let help =
            if AccessGuide.isNeeded {
                "Mac Inventory shows you the steps to allow it in System Settings."
            } else if isUpdate {
                "Turn on Mac Inventory in System Settings again, or add it with the + button if it isn’t on the list."
            } else {
                "Turn on Mac Inventory in System Settings, then come back."
            }
        return "\(reason) \(help) Nothing ever leaves your Mac."
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "lock.shield")
                .font(.title)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Allow Full Disk Access for complete results")
                    .font(.headline)
                Text(explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                Button("Open System Settings…", action: FullDiskAccess.openSettings)
                Button("Don’t Show Again", action: hide)
                    .buttonStyle(.borderless)
            }
        }
        .padding(16)
        .background(.orange.opacity(0.1), in: .rect(cornerRadius: 18))
    }
}

extension URL {
    /// Whether it's the disk image that the app comes on. It's still open when people start the app for the first time, and
    /// nobody wants to know what takes up space there.
    fileprivate var isInstaller: Bool {
        guard (try? resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true else { return false }
        return Bundle(url: appending(path: "Mac Inventory.app"))?.bundleIdentifier == Bundle.main.bundleIdentifier
    }
}

extension View {
    /// Runs an action whenever a disk is connected, removed or renamed.
    fileprivate func refreshes(on name: Notification.Name, _ action: @escaping @MainActor () -> Void) -> some View {
        onReceive(NSWorkspace.shared.notificationCenter.publisher(for: name)) { _ in action() }
    }
}
