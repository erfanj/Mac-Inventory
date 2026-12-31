import InventoryCore
import SwiftUI

/// Asks before an item is moved to the Trash.
struct TrashDialog: ViewModifier {
    let browser: Browser

    @AppStorage(Self.setting) private var confirmsTrash = true

    private static let setting = "confirmsTrash"

    /// Whether the person wants to be asked.
    static var isWanted: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? true }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(question, isPresented: isAsking, presenting: browser.trashCandidate) { candidate in
                Button("Move to Trash", role: .destructive) { browser.moveToTrash(candidate.item) }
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

    private var question: String {
        browser.trashCandidate.map { "Move “\($0.name)” to the Trash?" } ?? ""
    }
}

extension TrashCandidate {
    /// What the person should know before they decide.
    fileprivate var explanation: String {
        let contents = fileCount.map { "It contains \($0.asFileCount) and" } ?? "It"
        if size == 0 { return "\(contents) takes up no space of its own, so this won’t free any." }
        let shared = "shared with copies, snapshots or other names of the same \(fileCount == nil ? "file" : "files")"
        let effect =
            switch reclaimable {
            case nil: "Up to that much becomes free when you empty the Trash."
            case let bytes? where bytes.isNearlyAll(of: size): "That space becomes free when you empty the Trash."
            case let bytes? where (size - bytes).isNearlyAll(of: size):
                "Little or none of it becomes free when you empty the Trash, because it’s \(shared)."
            case let bytes?:
                "At least \(bytes.asFileSize) of it becomes free when you empty the Trash. The rest is \(shared)."
            }
        return "\(contents) uses \(size.asFileSize). \(effect)"
    }
}
