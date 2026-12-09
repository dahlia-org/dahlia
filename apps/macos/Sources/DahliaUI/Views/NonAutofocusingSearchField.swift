import AppKit
import SwiftUI

package struct NonAutofocusingSearchField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool

    package let placeholder: String

    package func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    package func makeNSView(context: Context) -> PickerSearchField {
        let searchField = PickerSearchField()
        searchField.delegate = context.coordinator
        searchField.placeholderString = placeholder
        return searchField
    }

    package func updateNSView(_ nsView: PickerSearchField, context: Context) {
        context.coordinator.parent = self
        nsView.placeholderString = placeholder

        if nsView.stringValue != text {
            nsView.stringValue = text
        }

        guard let window = nsView.window else { return }

        if isFocused {
            let currentEditor = nsView.currentEditor()
            guard window.firstResponder !== nsView, window.firstResponder !== currentEditor else { return }
            nsView.beginUserInitiatedFocus()
            window.makeFirstResponder(nsView)
            nsView.endUserInitiatedFocus()
        } else {
            let currentEditor = nsView.currentEditor()
            guard window.firstResponder === nsView || window.firstResponder === currentEditor else { return }
            window.makeFirstResponder(nil)
        }
    }

    @MainActor
    package final class Coordinator: NSObject, NSSearchFieldDelegate {
        package var parent: NonAutofocusingSearchField

        package init(parent: NonAutofocusingSearchField) {
            self.parent = parent
        }

        package func controlTextDidBeginEditing(_: Notification) {
            parent.isFocused = true
        }

        package func controlTextDidEndEditing(_: Notification) {
            parent.isFocused = false
        }

        package func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }

        package func control(_: NSControl, textView _: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            commandSelector == #selector(NSResponder.insertNewline(_:))
        }
    }

}

package final class PickerSearchField: NSSearchField {
    private var hasSuppressedAutomaticFocus = false
    private var userInitiatedFocus = false

    override package func becomeFirstResponder() -> Bool {
        if shouldSuppressAutomaticFocusAttempt {
            hasSuppressedAutomaticFocus = true
            return false
        }
        return super.becomeFirstResponder()
    }

    override package func mouseDown(with event: NSEvent) {
        beginUserInitiatedFocus()
        super.mouseDown(with: event)
        endUserInitiatedFocus()
    }

    package func beginUserInitiatedFocus() {
        userInitiatedFocus = true
    }

    package func endUserInitiatedFocus() {
        userInitiatedFocus = false
    }

    private var shouldSuppressAutomaticFocusAttempt: Bool {
        guard !hasSuppressedAutomaticFocus, !userInitiatedFocus else { return false }
        return NSApp.currentEvent?.type != .keyDown
    }
}
