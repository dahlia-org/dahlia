import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct AgentMemoryEditor: View {
    package let model: AgentLearningSettingsModel
    package let target: String
    @State var content: String
    package let onClose: () -> Void
    package let onSave: (String) -> Void
    @FocusState private var isFocused: Bool

    package var body: some View {
        let title = model.agentID != nil ? L10n.agentNotes : target == "user" ? L10n.agentMemoryUser : L10n.agentMemoryEnvironment
        ZStack {
            DahliaModalBackdrop(action: onClose)
                .disabled(model.isBusy)

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .font(.dahliaTitle2)
                        .accessibilityAddTraits(.isHeader)
                    Text(model.agentID != nil ? L10n.agentNotesExample
                        : target == "user" ? L10n.agentMemoryUserExample : L10n.agentMemoryEnvironmentExample)
                        .font(.dahliaSecondary)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TextEditor(text: $content)
                    .scrollContentBackground(.hidden)
                    .frame(height: 180)
                    .padding(8)
                    .background(.background, in: .rect(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(.separator, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .focused($isFocused)
                    .accessibilityLabel(title)
                    .disabled(model.isBusy)
                if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                HStack {
                    Spacer()
                    Button(L10n.cancel, action: onClose)
                        .buttonStyle(.dahlia())
                        .keyboardShortcut(.cancelAction)
                        .disabled(model.isBusy)
                    Button(L10n.save) { onSave(content) }
                        .buttonStyle(.dahlia(.primary))
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.isBusy || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(24)
            .frame(maxWidth: 540)
            .dahliaModalSurface()
            .padding(24)
        }
        .font(.dahliaBody)
        .onAppear { isFocused = true }
    }

    package init(
        model: AgentLearningSettingsModel,
        target: String,
        content: String,
        onClose: @escaping () -> Void,
        onSave: @escaping (String) -> Void
    ) {
        self.model = model
        self.target = target
        _content = State(initialValue: content)
        self.onClose = onClose
        self.onSave = onSave
    }
}
