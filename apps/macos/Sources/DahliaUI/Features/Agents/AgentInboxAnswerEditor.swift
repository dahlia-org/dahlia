import AppKit
import DahliaFoundation
import SwiftUI

struct AgentInboxAnswerEditor: NSViewRepresentable {
    @Binding var text: String
    let onSubmit: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        let editor = AgentInboxAnswerTextView()
        editor.isRichText = false
        editor.drawsBackground = false
        editor.allowsUndo = true
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = NSSize(width: 6, height: 6)
        editor.delegate = context.coordinator
        editor.onSubmit = context.coordinator.submit
        editor.setAccessibilityLabel(L10n.agentBotAnswer)
        scrollView.documentView = editor
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scrollView.documentView as? AgentInboxAnswerTextView else { return }
        _ = dynamicTypeSize
        editor.font = .dahliaBody
        editor.textColor = DahliaDesign.primaryTextNSColor
        editor.isEditable = isEnabled
        guard editor.string != text, !editor.hasMarkedText() else { return }
        let selection = editor.selectedRange()
        editor.string = text
        let location = min(selection.location, text.utf16.count)
        editor.setSelectedRange(NSRange(location: location, length: min(selection.length, text.utf16.count - location)))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AgentInboxAnswerEditor
        init(parent: AgentInboxAnswerEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
        }

        func submit(_ text: String) {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            parent.text = text
            parent.onSubmit()
        }
    }
}
