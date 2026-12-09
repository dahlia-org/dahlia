import AppKit
import DahliaFoundation
import SwiftUI

package struct ChatComposerInputRow: View {
    @Bindable var session: ChatSessionController
    package let configurationPresentation: Binding<Bool>?
    package let addPanel: ((CGRect) -> ChatAddPanel)?
    package let onDismissAddPanel: () -> Void
    @FocusState.Binding var isComposerFocused: Bool
    package let onToggleAddPanel: () -> Void
    package let onPasteImages: () -> Bool
    package let onSubmit: () -> Void
    package let onMoveCommand: (MoveCommandDirection) -> Void
    package let onExitCommand: () -> Void
    package let onHover: (HoverPhase) -> Void
    package var onComplete: () -> Bool = { false }
    package var handlesVerticalKeys = false

    @State private var isCommandPressed = false
    @State private var isAddButtonHovered = false
    @State private var windowBounds: CGRect = .zero
    @State private var addPanelSize: CGSize = .zero

    package var body: some View {
        @Bindable var composer = session.composer
        VStack(spacing: 0) {
            ChatComposerTextEditor(
                text: $composer.draft,
                isFocused: $isComposerFocused,
                onSubmit: onSubmit,
                onMoveCommand: onMoveCommand,
                onExitCommand: onExitCommand,
                onPasteImages: onPasteImages,
                onHover: onHover,
                onComplete: onComplete,
                handlesVerticalKeys: handlesVerticalKeys,
                onAlternateSubmit: { session.sendDraft(commandPressed: true) }
            )

            controlBar
        }
        .onModifierKeysChanged(mask: .command) { _, modifiers in
            isCommandPressed = modifiers.contains(.command)
        }
    }

    private var controlBar: some View {
        HStack(spacing: 10) {
            Button(action: onToggleAddPanel) {
                Label(L10n.addToChat, systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .dahliaFixedSymbol()
                    .frame(width: ChatDesign.controlSize, height: ChatDesign.controlSize)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(DahliaDesign.secondaryTextColor)
            .background(isAddButtonHovered ? DahliaDesign.contentHighlightColor : .clear, in: Circle())
            .onHover { isAddButtonHovered = $0 }
            .dahliaHoverHelp(label: L10n.addToChat, shortcut: "@")
            .onExitCommand(perform: onExitCommand)
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.bounds(of: .named(ChatAddPanelLayout.coordinateSpaceName))
                    ?? geometry.bounds(of: .named(DahliaWindowHeaderHelpLayout.windowCoordinateSpaceName)) ?? .zero
            } action: { windowBounds = $0 }
            .overlay(alignment: .topLeading) {
                if let addPanel {
                    addPanel(windowBounds)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { addPanelSize = $0 }
                        .dismissOnOutsideClick(perform: onDismissAddPanel)
                        .offset(ChatAddPanelLayout.offset(panelSize: addPanelSize, windowBounds: windowBounds))
                        .opacity(addPanelSize == .zero ? 0 : 1)
                }
            }
            .onChange(of: addPanel != nil) { _, isPresented in
                if !isPresented { addPanelSize = .zero }
            }
            .zIndex(addPanel == nil ? 0 : 1)

            ChatApprovalMethodButton(session: session)

            Spacer(minLength: 0)

            if session.composer.isLoading, session.composer.models.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: ChatDesign.controlSize, height: ChatDesign.controlSize)
                    .accessibilityLabel(L10n.chatModelLoading)
            } else if !session.composer.models.isEmpty {
                ChatConfigurationButton(
                    session: session,
                    externalPresentation: configurationPresentation
                )
            }

            ChatSendButton(session: session, isCommandPressed: isCommandPressed)
        }
    }
}

package struct ChatComposerTextEditor: View {
    @Binding var text: String
    @FocusState.Binding var isFocused: Bool
    package let onSubmit: () -> Void
    package let onMoveCommand: (MoveCommandDirection) -> Void
    package let onExitCommand: () -> Void
    package let onPasteImages: () -> Bool
    package let onHover: (HoverPhase) -> Void
    package var onComplete: () -> Bool = { false }
    package var handlesVerticalKeys = false
    package var onAlternateSubmit: (() -> Void)?

    private static let maximumLineCount = 13

    package var body: some View {
        // The capped text supplies intrinsic height while the two-line reference sets the minimum.
        ZStack(alignment: .topLeading) {
            Text(text.isEmpty ? " " : text)
                .lineLimit(Self.maximumLineCount)
            Text(verbatim: " \n ")
        }
        .font(.dahliaBody)
        .padding(.leading, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
        .hidden()
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.dahliaBody)
                    .focused($isFocused)
                    .scrollContentBackground(.hidden)
                    .padding(.leading, 3)
                    .padding(.vertical, 6)
                    .accessibilityLabel(L10n.messageDahliaAI)
                    .onMoveCommand(perform: onMoveCommand)
                    .onExitCommand(perform: onExitCommand)
                    .onKeyPress(.return, phases: .down, action: handleReturnKey)
                    .onKeyPress(.tab, phases: .down, action: handleTabKey)
                    .onKeyPress(.upArrow, phases: [.down, .repeat]) { handleVerticalKey($0, direction: .up) }
                    .onKeyPress(.downArrow, phases: [.down, .repeat]) { handleVerticalKey($0, direction: .down) }
                    .onKeyPress("v", phases: .down) { keyPress in
                        guard keyPress.modifiers.contains(.command), onPasteImages() else { return .ignored }
                        return .handled
                    }

                if Self.shouldShowPlaceholder(text: text, isFocused: isFocused) {
                    Text(L10n.messageDahliaAI)
                        .font(.dahliaBody)
                        .foregroundStyle(DahliaDesign.optionalTextColor)
                        .padding(.leading, 8)
                        .padding(.top, 6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
            .onContinuousHover(perform: onHover)
        }
    }

    package static func shouldShowPlaceholder(text: String, isFocused: Bool) -> Bool {
        text.isEmpty && !isFocused
    }

    private func handleVerticalKey(_ keyPress: KeyPress, direction: MoveCommandDirection) -> KeyPress.Result {
        guard handlesVerticalKeys,
              keyPress.modifiers.isDisjoint(with: [.shift, .control, .option, .command]),
              activeTextView?.hasMarkedText() != true else { return .ignored }
        onMoveCommand(direction)
        return .handled
    }

    private func handleReturnKey(_ keyPress: KeyPress) -> KeyPress.Result {
        if keyPress.modifiers.contains(.shift) {
            return .ignored
        }
        if activeTextView?.hasMarkedText() == true {
            return .ignored
        }
        if keyPress.modifiers.contains(.command), let onAlternateSubmit {
            onAlternateSubmit()
        } else {
            onSubmit()
        }
        return .handled
    }

    private func handleTabKey(_ keyPress: KeyPress) -> KeyPress.Result {
        guard !keyPress.modifiers.contains(.option),
              !keyPress.modifiers.contains(.command),
              !keyPress.modifiers.contains(.control)
        else {
            return .ignored
        }

        let textView = activeTextView
        if textView?.hasMarkedText() == true {
            return .ignored
        }
        if !keyPress.modifiers.contains(.shift), onComplete() {
            return .handled
        }
        if let textView, let window = textView.window {
            if keyPress.modifiers.contains(.shift) {
                window.selectPreviousKeyView(textView)
            } else {
                window.selectNextKeyView(textView)
            }
        }
        return .handled
    }

    private var activeTextView: NSTextView? {
        let window = NSApp.currentEvent?.window ?? NSApp.keyWindow
        return window?.firstResponder as? NSTextView
    }
}
