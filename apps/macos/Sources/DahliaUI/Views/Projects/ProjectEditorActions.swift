import DahliaFoundation
import SwiftUI

package struct ProjectEditorActions: View {
    package let actionTitle: String
    package let isSaving: Bool
    package let isSaveDisabled: Bool
    package let onCancel: () -> Void
    package let onDelete: (() -> Void)?
    package let onSave: () -> Void

    package var body: some View {
        HStack(spacing: 12) {
            if let onDelete {
                Button(L10n.deleteProject, systemImage: "trash", role: .destructive, action: onDelete)
                    .buttonStyle(.dahlia(.destructive))
                    .controlSize(.extraLarge)
                    .disabled(isSaving)
            }

            Spacer()

            Button(role: .cancel, action: onCancel) {
                Text(L10n.cancel)
                    .frame(minWidth: 72)
            }
            .buttonStyle(.dahlia())
            .controlSize(.extraLarge)
            .keyboardShortcut(.cancelAction)
            .disabled(isSaving)

            Button(action: onSave) {
                Group {
                    if isSaving {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(L10n.saving)
                    } else {
                        Text(actionTitle)
                    }
                }
                .frame(minWidth: 96)
            }
            .buttonStyle(.dahlia(.primary))
            .controlSize(.extraLarge)
            .disabled(isSaveDisabled || isSaving)
        }
    }

    package init(
        actionTitle: String,
        isSaving: Bool,
        isSaveDisabled: Bool,
        onCancel: @escaping () -> Void,
        onDelete: (() -> Void)? = nil,
        onSave: @escaping () -> Void
    ) {
        self.actionTitle = actionTitle
        self.isSaving = isSaving
        self.isSaveDisabled = isSaveDisabled
        self.onCancel = onCancel
        self.onDelete = onDelete
        self.onSave = onSave
    }
}
