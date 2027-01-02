import InventoryCore
import SwiftUI

/// Asks before something is moved to the Trash.
struct TrashDialog: ViewModifier {
    let browser: Browser

    @AppStorage(Self.setting) private var confirmsTrash = true

    private static let setting = "confirmsTrash"

    /// Whether the person wants to be asked.
    static var isWanted: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? true }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                browser.trashCandidate?.question ?? "", isPresented: isAsking, presenting: browser.trashCandidate
            ) { candidate in
                Button("Move to Trash", role: .destructive) {
                    browser.moveToTrash(candidate.items, treeRevision: candidate.treeRevision)
                }
            } message: { candidate in
                Text(candidate.explanation)
            }
            .dialogSuppressionToggle("Don’t ask again", isSuppressed: neverAsks)
    }

    private var isAsking: Binding<Bool> {
        Binding { browser.trashCandidate != nil } set: { if !$0 { browser.trashCandidate = nil } }
    }

    private var neverAsks: Binding<Bool> {
        Binding { !confirmsTrash } set: { confirmsTrash = !$0 }
    }
}

extension TrashCandidate {
    private var isSingle: Bool { items.count == 1 }

    fileprivate var question: String {
        "Move \(isSingle ? "“\(names[0])”" : items.count.asItemCount) to the Trash?"
    }

    /// What the person should know before they decide.
    fileprivate var explanation: String {
        // For one item, the question has its name already.
        let subject = isSingle ? "It" : Self.list(names, of: items.count)
        let (contain, use) = isSingle ? ("contains", "uses") : ("contain", "use")
        let contents = fileCount.map { "\(subject) \(contain) \($0.asFileCount) and" } ?? subject
        var sentences: [String]
        if size == 0, !isComplete {
            sentences = ["The scan hasn’t looked into everything inside, so nobody knows how much space this frees."]
        } else if size == 0 {
            sentences = [
                isSingle
                    ? "\(contents) takes up no space of its own, so this won’t free any."
                    : "\(contents) take up no space of their own, so this won’t free any."
            ]
        } else {
            sentences = ["\(contents) \(use) \(size.asFileSize).", effect] + [delay].compactMap(\.self)
        }
        if size > 0, !isComplete {
            sentences.append("There can be more, because the scan hasn’t looked into everything inside.")
        }
        if consequences.contains(.vanishesElsewhere) {
            sentences.append(
                "\(isSingle ? "It’s" : "Some of this is") kept in a cloud, so it also disappears from your other devices.")
        }
        if consequences.contains(.appsLoseData) {
            sentences.append("Apps keep settings and documents in the Library folder, and can lose them.")
        }
        if changedItems > 0 {
            sentences.append(
                changedItems == 1
                    ? "One more has changed since the scan. It stays where it is."
                    : "\(changedItems.formatted()) more have changed since the scan. They stay where they are.")
        }
        return sentences.joined(separator: " ")
    }

    private var effect: String {
        let isOneFile = isSingle && fileCount == nil
        let shared = "shared with copies, snapshots or other names of the same \(isOneFile ? "file" : "files")"
        return switch reclaimable?.bytes {
        case nil: "Up to that much becomes free when you empty the Trash."
        case let bytes? where bytes.isNearlyAll(of: size): "That space becomes free when you empty the Trash."
        case let bytes? where (size - bytes).isNearlyAll(of: size):
            "Little or none of it becomes free when you empty the Trash, because it’s \(shared)."
        case let bytes?:
            "At least \(bytes.asFileSize) of it becomes free when you empty the Trash. The rest is \(shared)."
        }
    }

    /// Why some of the space doesn't become free right away.
    private var delay: String? {
        guard let reclaimable, !snapshots.isEmpty else { return nil }
        let (bytes, held) = (reclaimable.bytes, reclaimable.held)
        if (bytes - held).isNearlyAll(of: bytes) { return nil }
        let part = held.isNearlyAll(of: bytes) ? "it" : "\(held.asFileSize) of it"
        return snapshots.allSatisfy { $0.kind == .local }
            ? "Local Time Machine snapshots can keep \(part) for another day, unless macOS needs the space sooner."
            : "Snapshots of the disk keep \(part) until they’re deleted as well."
    }

    /// For example: “Movie.mov”, “Music” and 10 more
    private static func list(_ names: [String], of count: Int) -> String {
        let shown = names.prefix(count <= 3 ? count : 2).map { "“\($0)”" }
        let rest = count - shown.count
        let last = rest > 0 ? "\(rest.formatted()) more" : shown.last ?? ""
        return "\(shown.dropLast(rest > 0 ? 0 : 1).joined(separator: ", ")) and \(last)"
    }
}
