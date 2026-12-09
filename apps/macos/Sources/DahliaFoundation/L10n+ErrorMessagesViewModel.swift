import Foundation

public extension L10n {

    // MARK: - Error Messages (ViewModel)

    static var speechRecognitionUnavailable: String { String(localized: "Speech recognition is not available on this Mac", bundle: bundle) }
    static func speechPreparationFailed(_ error: String) -> String { String(
        localized: "Failed to prepare speech recognition: \(error)",
        bundle: bundle
    ) }
    static func languageChangeFailed(_ error: String) -> String { String(localized: "Failed to change language: \(error)", bundle: bundle) }
    static var speechRecognitionNotReady: String { String(localized: "Speech recognition is not ready", bundle: bundle) }
    static var systemAudioCaptureStopped: String { String(localized: "System audio capture stopped", bundle: bundle) }
    static var microphoneCaptureStopped: String { String(localized: "Microphone capture stopped", bundle: bundle) }
    static var recording: String { String(localized: "Recording", bundle: bundle) }
    static var automaticRecordingStop: String { String(localized: "Automatic Recording Stop", bundle: bundle) }
    static var automaticMeetingEndRecordingStop: String { String(
        localized: "Automatically Stop Recording When the Meeting Ends",
        bundle: bundle
    ) }
    static var automaticMeetingEndRecordingStopDescription: String { String(
        localized: """
        Stop and save after both recording and supported meeting-app activity have lasted at least 30 seconds. \
        Browser activity also requires a recognized meeting window. In-person meetings are not detected.
        """,
        bundle: bundle
    ) }
    static var recordingCommandHint: String { String(
        localized: "Starts or stops recording for the selected meeting.",
        bundle: bundle
    ) }
    static var meetingContent: String { String(localized: "Meeting Content", bundle: bundle) }
}
