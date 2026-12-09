import DahliaFoundation
import SwiftUI

package struct WorkspaceSettingsDetailsView: View {
    package let workspace: WorkspaceRecord
    package let onClose: () -> Void

    package var body: some View {
        ZStack {
            DahliaModalBackdrop(action: onClose)

            VStack(alignment: .leading, spacing: 20) {
                ProjectEditorSheetHeader(title: L10n.workspaceDetails, isDisabled: false, onClose: onClose)

                Form {
                    Section {
                        LabeledContent(L10n.workspaceName, value: workspace.name)
                        LabeledContent(L10n.localExportFolder) {
                            Text(workspace.path ?? L10n.noLocalExportFolder)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        LabeledContent(L10n.summaryOutputLanguage, value: workspace.generationSettings.outputLanguage.displayName)
                    }
                }
                .formStyle(.grouped)
                .textSelection(.enabled)

                HStack {
                    Spacer()
                    Button(L10n.close, action: onClose)
                        .buttonStyle(.dahlia())
                        .keyboardShortcut(.cancelAction)
                }
            }
            .font(.dahliaBody)
            .padding(24)
            .frame(width: 560, height: 360)
            .dahliaModalSurface()
        }
    }

}
