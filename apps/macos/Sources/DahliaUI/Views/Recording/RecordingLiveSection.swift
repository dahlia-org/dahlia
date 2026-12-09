import DahliaDomain
import DahliaFoundation
import SwiftUI

/// The recording panel's live features: the language they recognize in, subtitles, and the Canvas update.
package struct RecordingLiveSection<LanguageMenu: View>: View {
    @Bindable var viewModel: RecordingStore
    package var sidebarViewModel: SidebarViewModel
    @Binding var subtitlesEnabled: Bool
    package let languageMenu: LanguageMenu
    @Environment(ChatCoordinator.self) private var chatCoordinator
    @Preference(UIPreferenceKeys.liveCanvasEnabled) private var canvasEnabled = false
    private var liveCanvas: LiveCanvasCoordinator { viewModel.liveCanvas }

    package var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.recordingLive)
                .font(.dahliaSecondary.weight(.semibold))
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .padding(.leading, 2)
            languageMenu
            RecordingToggleRow(
                title: L10n.subtitles, systemImage: "text.bubble", isOn: $subtitlesEnabled,
                help: L10n.liveSubtitlesHelp,
                value: subtitlesEnabled ? L10n.liveSubtitlesOnStatus : L10n.liveSubtitlesOffStatus
            )
            RecordingToggleRow(
                title: L10n.liveCanvas, systemImage: "sparkles.rectangle.stack", isOn: Binding(get: { canvasEnabled }, set: { setCanvasEnabled($0) }),
                help: L10n.liveCanvasHelp, note: canvasNote
            )
        }
    }

    private var canvasNote: String? {
        guard canvasEnabled else { return nil }
        if liveCanvas.failedMeetingID != nil,
           liveCanvas.failedMeetingID == (viewModel.recordingMeetingId ?? viewModel.details.currentMeetingId) { return L10n.liveCanvasFailed }
        return viewModel.savesSpeechWhileRecording ? nil : L10n.liveCanvasNextRecording
    }

    /// Kept for later recordings; turning it on now starts the chat only when this recording already saves its speech.
    private func setCanvasEnabled(_ enabled: Bool) {
        canvasEnabled = enabled
        guard enabled else {
            liveCanvas.stop()
            return
        }
        guard viewModel.isListening, viewModel.savesSpeechWhileRecording, let meetingID = viewModel.recordingMeetingId,
              let dbQueue = viewModel.details.documentDatabaseQueue, let workspaceID = sidebarViewModel.currentWorkspace?.id else { return }
        liveCanvas.start(meetingID: meetingID, workspaceID: workspaceID, dbQueue: dbQueue, chatCoordinator: chatCoordinator, fromStart: true)
    }
}

private struct RecordingToggleRow: View {
    package let title: String
    package let systemImage: String
    @Binding var isOn: Bool
    package let help: String
    package var value: String?
    package var note: String?

    package var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.dahliaSecondary)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.dahliaSecondary.weight(.semibold))
                    .foregroundStyle(DahliaDesign.primaryTextColor)
                    .lineLimit(1)
                SettingsInfoButton(help: help)
                    .font(.dahliaSecondary)
                Spacer(minLength: 0)
                Toggle(title, isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.dahliaSwitch)
                    .controlSize(.small)
                    .accessibilityValue(value ?? "")
            }
            if let note {
                Text(note)
                    .font(.dahliaSecondary)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .padding(.leading, 20)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DahliaDesign.Highlight.regularCornerRadius)
                .fill(Color.primary.opacity(0.06))
        )
    }

}
