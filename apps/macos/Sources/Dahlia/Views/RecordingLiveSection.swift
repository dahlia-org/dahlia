import SwiftUI

/// The recording panel's live features: the language they recognize in, subtitles, and the Canvas update.
struct RecordingLiveSection<LanguageMenu: View>: View {
    @ObservedObject var viewModel: CaptionViewModel
    var sidebarViewModel: SidebarViewModel
    @Binding var subtitlesEnabled: Bool
    let languageMenu: LanguageMenu
    @Environment(ChatCoordinator.self) private var chatCoordinator
    @AppStorage("liveCanvasEnabled") private var canvasEnabled = false
    private let liveCanvas = LiveCanvasCoordinator.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.recordingLive)
                .font(.dahliaSecondary.weight(.semibold))
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .padding(.leading, 2)
            languageMenu
            RecordingToggleRow(
                title: L10n.subtitles, systemImage: "text.bubble", isOn: $subtitlesEnabled,
                help: subtitlesEnabled ? L10n.hideLiveSubtitles : L10n.showLiveSubtitles,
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
           liveCanvas.failedMeetingID == (viewModel.recordingMeetingId ?? viewModel.currentMeetingId) { return L10n.liveCanvasFailed }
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
              let dbQueue = viewModel.documentDatabaseQueue, let workspaceID = sidebarViewModel.currentWorkspace?.id else { return }
        liveCanvas.start(meetingID: meetingID, workspaceID: workspaceID, dbQueue: dbQueue, chatCoordinator: chatCoordinator, fromStart: true)
    }
}

private struct RecordingToggleRow: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    let help: String
    var value: String?
    var note: String?

    var body: some View {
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                Toggle(title, isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.dahliaSwitch)
                    .controlSize(.small)
                    .accessibilityValue(value ?? "")
                    .help(help)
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
