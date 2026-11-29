import SwiftUI

/// Summary or image analysis settings for the app account, shown under the meeting processing flow.
struct AccountProcessingSettingsView: View {
    var target: LocalSummarySettingsRows.Target
    @Environment(MainWindowNavigation.self) private var navigation
    @ObservedObject private var settings = AppSettings.shared
    @Bindable private var workspaceSettings = WorkspaceAISettingsModel.shared

    var body: some View {
        Group {
            if let error = workspaceSettings.errorMessage {
                Section { SettingsStatusMessage(text: error, systemImage: "exclamationmark.triangle", tint: .orange) }
            }
            if settings.currentWorkspace != nil {
                Section {
                    switch target {
                    case .summary:
                        LabeledContent(L10n.summaryProcessingLocation, value: L10n.localProcessing)
                        LocalSummarySettingsRows()
                        Picker(L10n.summaryStyle, selection: $workspaceSettings.generationSettings.summary.style) {
                            ForEach(SummaryStyle.allCases) { Text($0.displayName).font(.dahliaBody).tag($0) }
                        }
                        Text(workspaceSettings.generationSettings.summary.style.description).foregroundStyle(.secondary)
                    case .imageAnalysis:
                        Toggle(L10n.imageAnalysisEnabled, isOn: $workspaceSettings.generationSettings.imageAnalysis.enabled)
                        LocalSummarySettingsRows(targets: [.imageAnalysis])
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
