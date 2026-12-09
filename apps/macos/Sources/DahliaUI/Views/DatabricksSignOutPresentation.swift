import DahliaFoundation
import SwiftUI

package struct DatabricksSignOutPresentation: ViewModifier {
    @Environment(WorkspaceAISettingsModel.self) private var settings

    package func body(content: Content) -> some View {
        ZStack {
            content
                .disabled(settings.pendingDatabricksSignOut != nil)
                .accessibilityHidden(settings.pendingDatabricksSignOut != nil)

            if let connection = settings.pendingDatabricksSignOut {
                ZStack {
                    DahliaModalBackdrop(action: settings.cancelDatabricksSignOut)

                    VStack(alignment: .leading, spacing: 20) {
                        ProjectEditorSheetHeader(
                            title: L10n.signOutDahliaConnection(connection.displayName),
                            isDisabled: false,
                            onClose: settings.cancelDatabricksSignOut
                        )

                        Text(L10n.databricksSignOutDescription)
                            .foregroundStyle(DahliaDesign.secondaryTextColor)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 12) {
                            Spacer()

                            Button(L10n.cancel, role: .cancel, action: settings.cancelDatabricksSignOut)
                                .buttonStyle(.dahlia())
                                .keyboardShortcut(.cancelAction)

                            Button(L10n.signOut, role: .destructive) {
                                Task { await settings.confirmDatabricksSignOut() }
                            }
                            .buttonStyle(.dahlia(.destructive))
                        }
                        .controlSize(.extraLarge)
                    }
                    .font(.dahliaBody)
                    .padding(24)
                    .frame(width: 480)
                    .dahliaModalSurface()
                }
            }
        }
    }
}
