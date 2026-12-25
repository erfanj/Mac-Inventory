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
                    Text("\(progress.files.formatted()) files")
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
            .frame(width: 330)
            Button("Stop", action: browser.stopScanning)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .floatingPanel()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scanStatus")
    }

    /// For a volume, it's known how much there is to find. For a folder, it isn't.
    private var fraction: Double? {
        guard let volume = browser.target?.volume, volume.capacity > volume.free else { return nil }
        return min(Double(browser.progress.allocated) / Double(volume.capacity - volume.free), 1)
    }
}
