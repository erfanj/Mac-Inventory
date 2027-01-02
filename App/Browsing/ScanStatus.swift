import InventoryCore
import SwiftUI

/// Shows how far a scan is.
struct ScanStatus: View {
    let browser: Browser

    var body: some View {
        let progress = browser.progress
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(progress.files.asFileCount)
                    Spacer()
                    Text(progress.allocated.asFileSize)
                }
                .font(.headline)
                .monospacedDigit()
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                Text(progress.currentPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: 330)
            Button("Stop", action: browser.stopScanning)
                .controlSize(.large)
                .fixedSize()
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .floatingPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scanStatus")
    }

    /// For a disk, it's known how much there is to find. For a folder it isn't, and for a server it can be far too much.
    private var fraction: Double? {
        guard let target = browser.target, !target.isOnServer, let space = target.space, space.capacity > space.free else {
            return nil
        }
        return min(Double(browser.progress.allocated) / Double(space.capacity - space.free), 1)
    }
}

/// Shows that a file is being written.
struct WritingStatus: View {
    let browser: Browser
    let file: UnfinishedFile

    var body: some View {
        HStack(spacing: 14) {
            ProgressView()
                .controlSize(.small)
            // Otherwise, it would look as if the app ignored whoever wants to quit it.
            Text("Saving “\(file.name)”" + (Quitting.shared.isWanted ? " before quitting…" : "…"))
                .lineLimit(1)
                .truncationMode(.middle)
            Button("Stop") { browser.stopWriting(file) }
        }
        .frame(maxWidth: 400)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .floatingPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("writingStatus")
    }
}
