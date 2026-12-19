import AppKit

final class AgentInboxAnswerTextView: NSTextView {
    var onSubmit: ((String) -> Void)?

    override func keyDown(with event: NSEvent) {
        // Check composition before AppKit commits it, so that Return cannot also submit the answer.
        guard isEditable, event.keyCode == 36 || event.keyCode == 76, !hasMarkedText() else {
            super.keyDown(with: event)
            return
        }
        if event.modifierFlags.contains(.shift) {
            insertNewlineIgnoringFieldEditor(nil)
        } else {
            onSubmit?(string)
        }
    }

    override func insertTab(_: Any?) { window?.selectNextKeyView(self) }
    override func insertBacktab(_: Any?) { window?.selectPreviousKeyView(self) }
}
