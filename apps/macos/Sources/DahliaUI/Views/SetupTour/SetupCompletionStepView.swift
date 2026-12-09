import DahliaFoundation
import SwiftUI

package struct SetupCompletionStepView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var permissionModel = PermissionGuideModel()
    package var model: SetupTourModel
    package let onReviewPermissions: () -> Void
    package let onRetry: () -> Void

    package var body: some View {
        Form {
            Section {
                LabeledContent(
                    L10n.languageRange,
                    value: AppLanguageSelectionRow.selectionSummary(
                        scope: settings.appLanguageScope,
                        identifiers: settings.enabledLanguageIdentifiers
                    )
                )
            } header: {
                Text(L10n.setupSummary)
                    .font(.dahliaSectionHeader)
            }

            Section {
                ForEach(PermissionSetupStepView.permissions) { permission in
                    LabeledContent(permission.title) {
                        HStack {
                            let status = permissionModel.status(for: permission)
                            Label(status.label, systemImage: status.systemImage)

                            if status != .granted {
                                Button(L10n.edit, action: onReviewPermissions)
                                    .buttonStyle(.dahlia())
                            }
                        }
                    }
                }
            } header: {
                Text(L10n.permissions)
                    .font(.dahliaSectionHeader)
            }

            if model.mode == .initial, model.isPreparingWorkspace {
                Section {
                    ProgressView(L10n.setupPreparingWorkspace)
                }
            }

            if let errorMessage = model.errorMessage {
                Section {
                    SettingsStatusMessage(
                        text: errorMessage,
                        systemImage: "exclamationmark.triangle.fill",
                        tint: .red
                    )

                    Button(L10n.retry, action: onRetry)
                        .buttonStyle(.dahlia())
                        .disabled(model.isCompleting)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 440)
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            permissionModel.refresh()
        }
    }

}
