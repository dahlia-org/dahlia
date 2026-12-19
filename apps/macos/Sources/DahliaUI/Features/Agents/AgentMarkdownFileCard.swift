import DahliaDomain
import DahliaFoundation
import SwiftUI

/// An agent's `SOUL.md` or `MEMORY.md`, read as formatted Markdown and edited as plain text in one card.
package struct AgentMarkdownFileCard: View {
    @Environment(\.resourceLocator) private var resources
    let title: String
    let help: String
    let isBusy: Bool
    let error: String?
    let onShowInFinder: () -> Void
    package let onClose: () -> Void
    package let onSave: (String) -> Void
    private let saved: String
    @State private var content: String
    @State private var editing: Bool
    @FocusState private var isFocused: Bool

    package var body: some View {
        ZStack {
            DahliaModalBackdrop(action: onClose)
                .disabled(isBusy)

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(verbatim: title)
                            .font(.dahliaTitle2)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        DahliaSegmentedPicker(title: title, selection: $editing, options: [false, true]) {
                            $0 ? L10n.edit : L10n.agentFileRead
                        }
                        .labelsHidden()
                        Button(L10n.agentBotShowInFinder, systemImage: "arrow.up.forward.square", action: onShowInFinder)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.dahlia(.borderless))
                            .dahliaHoverHelp(label: L10n.agentBotShowInFinder)
                    }
                    Text(help)
                        .font(.dahliaSecondary)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Group {
                    if editing {
                        TextEditor(text: $content)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(.background, in: .rect(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(.separator, lineWidth: 1)
                                    .allowsHitTesting(false)
                            }
                            .focused($isFocused)
                            .accessibilityLabel(title)
                            .onAppear { isFocused = true }
                    } else if content.nilIfBlank == nil {
                        Text(L10n.agentBotSoulEmpty).foregroundStyle(.secondary)
                    } else {
                        // The page scrolls the file and lays it out outside the app's MainActor.
                        ChatWebSurface(
                            resourceLocator: resources,
                            contentID: title,
                            rows: [.assistant(.init(id: "file", markdown: content, reasoningTitle: "", tools: []))],
                            baseSize: DahliaTypography.baseSize
                        )
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 360, alignment: .topLeading)
                .disabled(isBusy)
                if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                HStack {
                    Spacer()
                    if editing {
                        Button(L10n.cancel) {
                            content = saved
                            editing = false
                        }
                        .buttonStyle(.dahlia())
                        .keyboardShortcut(.cancelAction)
                        .disabled(isBusy)
                        Button(L10n.save) { onSave(content) }
                            .buttonStyle(.dahlia(.primary))
                            .keyboardShortcut(.defaultAction)
                            .disabled(isBusy)
                    } else {
                        Button(L10n.close, action: onClose)
                            .buttonStyle(.dahlia())
                            .keyboardShortcut(.cancelAction)
                            .disabled(isBusy)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 640)
            .dahliaModalSurface()
            .padding(24)
        }
        .font(.dahliaBody)
    }

    /// An empty file opens for editing, since there is nothing to read.
    package init(
        title: String,
        help: String,
        isBusy: Bool,
        error: String?,
        content: String,
        editing: Bool? = nil,
        onShowInFinder: @escaping () -> Void,
        onClose: @escaping () -> Void,
        onSave: @escaping (String) -> Void
    ) {
        self.title = title
        self.help = help
        self.isBusy = isBusy
        self.error = error
        saved = content
        _content = State(initialValue: content)
        _editing = State(initialValue: editing ?? (content.nilIfBlank == nil))
        self.onShowInFinder = onShowInFinder
        self.onClose = onClose
        self.onSave = onSave
    }
}

/// One file of the agent in the settings list; the whole row opens its card.
struct AgentFileRow: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.dahlia(.borderless))
        // The padding sits inside the hover tint, so the text lines up with the rows above.
        .padding(.horizontal, -10)
    }
}
