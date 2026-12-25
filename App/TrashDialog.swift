import InventoryCore
import SwiftUI

/// Asks before an item is moved to the Trash, unless that's turned off in the settings.
struct TrashDialog: ViewModifier {
    @Bindable var browser: Browser

    @AppStorage("confirmsTrash") private var confirmsTrash = true

    func body(content: Content) -> some View {
        content
            .confirmationDialog(question, isPresented: isAsking, presenting: browser.trashCandidate) { candidate in
                Button("Move to Trash", role: .destructive) { browser.moveToTrash(candidate) }
            } message: { candidate in
                Text(explanation(candidate))
            }
            .dialogSuppressionToggle("Don’t ask again", isSuppressed: neverAsks)
            .onChange(of: browser.trashCandidate) { _, candidate in
                guard let candidate, !confirmsTrash else { return }
                browser.trashCandidate = nil
                browser.moveToTrash(candidate)
            }
    }

    private var isAsking: Binding<Bool> {
        Binding { confirmsTrash && browser.trashCandidate != nil } set: { if !$0 { browser.trashCandidate = nil } }
    }

    private var neverAsks: Binding<Bool> {
        Binding { !confirmsTrash } set: { confirmsTrash = !$0 }
    }

    private var question: String {
        guard let tree = browser.tree, let candidate = browser.trashCandidate else { return "" }
        return "Move “\(tree.name(of: candidate))” to the Trash?"
    }

    private func explanation(_ id: NodeID) -> String {
        guard let node = browser.tree?[id] else { return "" }
        let contents = node.isDirectory ? "It contains \(Int(node.fileCount).formatted()) files and" : "It"
        return "\(contents) uses \(node.allocated.asFileSize). That space becomes free when you empty the Trash."
    }
}
