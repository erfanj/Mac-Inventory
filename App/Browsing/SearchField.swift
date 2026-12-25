import AppKit
import SwiftUI

/// The system's search field.
///
/// SwiftUI's `searchable` can put one into a sidebar, too. But on macOS 15, none shows up there (seen on 15.8), maybe
/// because this sidebar isn't a `List`.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    /// Whenever this goes up, the cursor moves into the field.
    let focusRequests: Int
    /// The Down arrow key does this.
    let goToResults: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.controlSize = .large
        field.placeholderString = prompt
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.changeText)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        let previous = context.coordinator.view
        context.coordinator.view = self
        if field.stringValue != text { field.stringValue = text }
        // The focus can't move before SwiftUI is done with this update.
        if focusRequests != previous.focusRequests { Task { field.window?.makeFirstResponder(field) } }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        fileprivate var view: SearchField

        fileprivate init(_ view: SearchField) { self.view = view }

        @objc fileprivate func changeText(_ field: NSSearchField) { view.text = field.stringValue }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.moveDown(_:)):
                view.goToResults()
                return true
            case #selector(NSResponder.cancelOperation(_:)) where control.stringValue.isEmpty:
                // The field deletes the text by itself. If there's none, this leaves the field.
                control.window?.makeFirstResponder(control.window?.initialFirstResponder)
                return true
            default:
                return false
            }
        }
    }
}
