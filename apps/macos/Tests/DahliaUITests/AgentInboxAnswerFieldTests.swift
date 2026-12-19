import DahliaFoundation
@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing

    extension NativeUIInteractionTests {
        @MainActor
        struct AgentInboxAnswerFieldTests {
            @Test
            func returnSubmitsButCompositionConfirmationAndShiftReturnDoNot() throws {
                let suite = "AgentInboxAnswerFieldTests.\(UUID())"
                let defaults = try #require(UserDefaults(suiteName: suite))
                defer { defaults.removePersistentDomain(forName: suite) }
                var text = "Draft"
                var submissions: [String] = []
                let host = NSHostingView(rootView: AgentInboxAnswerField(text: Binding(get: { text }, set: { text = $0 })) {
                    submissions.append(text)
                }
                .padding(16)
                .dahliaAppearance()
                .environment(PreferencesStore(defaults: defaults)))
                host.frame = CGRect(x: 0, y: 0, width: 500, height: 160)
                let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.close() }
                window.makeKeyAndOrderFront(nil)
                host.layoutSubtreeIfNeeded()
                if let field = descendant(NSTextField.self, in: host) { #expect(window.makeFirstResponder(field)) }
                let editor = try #require((window.firstResponder as? NSTextView) ?? descendant(NSTextView.self, in: host))
                #expect(window.makeFirstResponder(editor))

                editor.setMarkedText(
                    "へんかん",
                    selectedRange: NSRange(location: 4, length: 0),
                    replacementRange: NSRange(location: 0, length: editor.string.utf16.count)
                )
                #expect(editor.hasMarkedText())
                try sendReturn(to: window)
                #expect(submissions.isEmpty)

                editor.unmarkText()
                editor.insertText("確定した回答", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                try sendReturn(to: window, modifiers: .shift)
                #expect(submissions.isEmpty)
                #expect(text == "確定した回答\n")

                try sendReturn(to: window)
                #expect(submissions == ["確定した回答\n"])
                #expect(text == "確定した回答\n")

                editor.insertText("   ", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                try sendReturn(to: window)
                #expect(submissions.count == 1)
            }

            private func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
                (view as? T) ?? view.subviews.lazy.compactMap { descendant(type, in: $0) }.first
            }

            private func sendReturn(to window: NSWindow, modifiers: NSEvent.ModifierFlags = []) throws {
                let event = try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                    isARepeat: false, keyCode: 36
                ))
                window.sendEvent(event)
            }
        }
    }
#endif
