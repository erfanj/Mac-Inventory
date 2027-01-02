import InventoryCore
import SwiftUI

/// Tells how much space some items would really free. It's only there if that's less than their size, or if it takes so
/// long to find out that someone has to ask for it.
struct ReclaimableRow: View {
    let measurement: Measurement
    /// What the items take up now.
    let size: Int64
    /// Whether someone has asked for it.
    @Binding var isWanted: Bool

    private let title = "Freed by deleting"

    var body: some View {
        switch measurement.result {
        case .freed(let freed) where !freed.bytes.isNearlyAll(of: size):
            let isHardlyAny = (size - freed.bytes).isNearlyAll(of: size)
            LabeledContent(title, value: isHardlyAny ? "little or nothing" : "at least \(freed.bytes.asFileSize)")
                .explained(
                    by: "The rest is shared with copies, snapshots or other names of the same files. It stays on disk "
                        + "until all of them are gone.")
        case .freed where isWanted:
            LabeledContent(title, value: "all of it")
        case .tooManyFiles(let count):
            LabeledContent(title) {
                Button("Measure") { isWanted = true }
                    .controlSize(.small)
            }
            .explained(
                by: "Copies, snapshots and other names can share space with these files. Asking the disk about "
                    + "\(count.asFileCount) takes a while.")
        case .measuring(let progress):
            LabeledContent(title) {
                ProgressView(value: progress)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
            }
        default:
            EmptyView()
        }
    }
}
