import DahliaFoundation
import SwiftUI

/// 選択中のアカウントの文字起こし設定。
package struct TranscriptionSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(WorkspaceAISettingsModel.self) private var workspaceSettings
    package let supportedLocales: [Locale]
    package let isLoadingLocales: Bool

    package var body: some View {
        Section {
            TranscriptionLanguagePicker(supportedLocales: supportedLocales)
                .disabled(isLoadingLocales)
            LabeledContent(L10n.transcriptionModel, value: "Apple Speech")
        } header: {
            Text(L10n.transcription)
                .font(.dahliaSectionHeader)
        }

        if let error = workspaceSettings.errorMessage {
            Section { SettingsStatusMessage(text: error, systemImage: "exclamationmark.triangle", tint: .orange) }
        }

        Section {
            if settings.currentWorkspace != nil {
                Toggle(L10n.automaticRecordingProcessing, isOn: Bindable(workspaceSettings).generationSettings.automaticProcessing)
                    .toggleStyle(.dahliaSwitch)
            }
            Toggle(isOn: Bindable(settings).exportBatchSummaryToWorkspace) {
                Text(L10n.exportBatchSummaryToWorkspace)
                Text(L10n.exportBatchSummaryToWorkspaceDescription)
            }
            .toggleStyle(.dahliaSwitch)
        } header: {
            Text(L10n.settingsAfterRecording)
                .font(.dahliaSectionHeader)
        }

        Section {
            Toggle(isOn: Bindable(settings).automaticMeetingEndRecordingStopEnabled) {
                Text(L10n.automaticMeetingEndRecordingStop)
                Text(L10n.automaticMeetingEndRecordingStopDescription)
            }
            .toggleStyle(.dahliaSwitch)
        } header: {
            Text(L10n.recordingStopDetection)
                .font(.dahliaSectionHeader)
        }
    }

}
