import DahliaFoundation
import SwiftUI

package struct WorkspaceAppearanceButton: View {
    package let workspace: WorkspaceRecord
    package let onSave: (ProjectAppearance) async -> Bool

    @State private var isPresented = false
    @State private var draft = ProjectAppearance.workspaceDefault
    @State private var isSaving = false

    package var body: some View {
        Button {
            draft = workspace.appearance ?? .workspaceDefault
            isPresented = true
        } label: {
            WorkspaceIcon(workspace: workspace)
                .padding(6)
                .contentShape(.rect)
        }
        .buttonStyle(WorkspaceSettingsButtonStyle())
        .help(L10n.appearance)
        .accessibilityLabel(L10n.appearance)
        .popover(isPresented: $isPresented) {
            VStack {
                ProjectAppearancePicker(appearance: $draft)
                    .disabled(isSaving)
                HStack {
                    Button(L10n.cancel) { isPresented = false }
                    Spacer()
                    Button(L10n.save) {
                        isSaving = true
                        Task {
                            if await onSave(draft) { isPresented = false }
                            isSaving = false
                        }
                    }
                    .buttonStyle(.dahlia(.primary))
                }
                .disabled(isSaving)
                .padding([.horizontal, .bottom], 12)
            }
        }
    }

}
