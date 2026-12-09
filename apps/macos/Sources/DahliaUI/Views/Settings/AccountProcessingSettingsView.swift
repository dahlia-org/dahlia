import DahliaFoundation
import SwiftUI

/// Summary or image analysis settings for the app account, shown under the meeting processing flow.
package struct AccountProcessingSettingsView: View {
    @Environment(PiApplicationServices.self) private var pi
    package var target: LocalSummarySettingsRows.Target
    @Environment(MainWindowNavigation.self) private var navigation
    @Environment(AppSettings.self) private var settings
    @Environment(WorkspaceAISettingsModel.self) private var workspaceSettings

    package var body: some View {
        Group {
            if let error = workspaceSettings.errorMessage {
                Section { SettingsStatusMessage(text: error, systemImage: "exclamationmark.triangle", tint: .orange) }
            }
            if settings.currentWorkspace != nil {
                Section {
                    switch target {
                    case .summary:
                        LabeledContent(L10n.summaryProcessingLocation, value: L10n.localProcessing)
                        LocalSummarySettingsRows(runtime: pi.runtime)
                        Picker(L10n.summaryStyle, selection: Bindable(workspaceSettings).generationSettings.summary.style) {
                            ForEach(SummaryStyle.allCases) { Text($0.displayName).font(.dahliaBody).tag($0) }
                        }
                        Text(workspaceSettings.generationSettings.summary.style.description).foregroundStyle(.secondary)
                    case .imageAnalysis:
                        Toggle(L10n.imageAnalysisEnabled, isOn: Bindable(workspaceSettings).generationSettings.imageAnalysis.enabled)
                        LocalSummarySettingsRows(runtime: pi.runtime, targets: [.imageAnalysis])
                    }
                } header: {
                    Text(target == .summary ? L10n.settingsSummaryOutput : L10n.imageAnalysis)
                        .font(.dahliaSectionHeader)
                } footer: {
                    // The choices list only the models turned on in Models.
                    Button(L10n.meetingProcessingOpenModelSettings) {
                        navigation.openSettings(category: .modelProvider)
                    }
                    .buttonStyle(.dahlia())
                }
            } else {
                ContentUnavailableView(L10n.noWorkspaceSelected, systemImage: "person.crop.circle")
            }
        }
        .toggleStyle(.dahliaSwitch)
    }

}
