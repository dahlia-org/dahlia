import DahliaFoundation

package enum MeetingProcessingStep: Hashable, Sendable {
    case audio, video, liveTranscription, transcription, screenshots, imageAnalysis, summary, workspace

    package var title: String {
        switch self {
        case .audio: L10n.meetingProcessingAudio
        case .video: L10n.meetingProcessingVideo
        case .liveTranscription: L10n.meetingProcessingLiveTranscription
        case .transcription: L10n.transcription
        case .screenshots: L10n.meetingProcessingScreenshotCapture
        case .imageAnalysis: L10n.meetingProcessingImageRecognition
        case .summary: L10n.meetingProcessingSummaryGeneration
        case .workspace: L10n.workspaceSettings
        }
    }

    package var symbol: String {
        switch self {
        case .audio: "waveform.badge.microphone"
        case .video: "video"
        case .liveTranscription: "captions.bubble"
        case .transcription: "text.alignleft"
        case .screenshots: "camera.viewfinder"
        case .imageAnalysis: "text.below.photo"
        case .summary: "sparkles"
        case .workspace: "square.stack.3d.up"
        }
    }
}
