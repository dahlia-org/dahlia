import Foundation

public extension L10n {

    // MARK: - Control Panel

    static var preparingSpeechRecognition: String { String(localized: "Preparing speech recognition...", bundle: bundle) }
    static var transcription: String { String(localized: "Transcription", bundle: bundle) }
    static var stop: String { String(localized: "Stop", bundle: bundle) }
    static var startRecording: String { String(localized: "Start Recording", bundle: bundle) }

    static func notificationRecordingUnavailable(_ title: String) -> String {
        String(format: String(
            localized: "Could not start recording “%@”. Finish the current recording or enable an audio source, then try again.",
            bundle: bundle
        ), title)
    }

    static var stopRecording: String { String(localized: "Stop Recording", bundle: bundle) }
    static var recordingSessionAlreadyActive: String { String(localized: "A recording session is already active.", bundle: bundle) }
    static var recordingSessionNotActive: String { String(localized: "No recording session is active.", bundle: bundle) }
    static var stopTranscribing: String { String(localized: "Stop transcribing", bundle: bundle) }
    static var resume: String { String(localized: "Resume", bundle: bundle) }
    static var record: String { String(localized: "Record", bundle: bundle) }
    static var export: String { String(localized: "Export", bundle: bundle) }
    static var screen: String { String(localized: "Screen", bundle: bundle) }
    static var source: String { String(localized: "Source", bundle: bundle) }
    static var notSelected: String { String(localized: "Not Selected", bundle: bundle) }
    static var entireDesktop: String { String(localized: "Entire Desktop", bundle: bundle) }
    static var screenshotDisplayUnavailable: String { String(localized: "Display not found", bundle: bundle) }
    static var screenshotEncodingFailed: String { String(localized: "Screenshot encoding failed", bundle: bundle) }
    static var screenshotSourceUnavailable: String { String(localized: "Screenshot source is not selected or is unavailable", bundle: bundle) }
    static func screenshotCaptureFailed(_ reason: String)
        -> String { String(localized: "Screenshot capture failed: \(reason)", bundle: bundle) }
    static func screenshotDownloadFailed(_ reason: String) -> String { String(
        localized: "Screenshot download failed: \(reason)",
        bundle: bundle
    ) }
    static var automaticScreenshots: String { String(localized: "Automatic Screenshots", bundle: bundle) }
    static var automaticScreenshotsDescription: String { String(
        localized: "Capture the screen during recording and save a new image when the display changes significantly.",
        bundle: bundle
    ) }
    static var adaptiveScreenshotInterval: String { String(localized: "Adaptive Screenshot Interval", bundle: bundle) }
    static var adaptiveScreenshotIntervalDescription: String { String(
        localized: "Save a screenshot once the screen stops changing instead of checking at a fixed interval.",
        bundle: bundle
    ) }
    static var screenshotInterval: String { String(localized: "Screenshot Interval", bundle: bundle) }
    static var adaptiveScreenshotIntervalFallbackDescription: String { String(
        localized: "Dahlia checks gradual changes, and screens that mostly keep moving such as full-screen video, at this interval.",
        bundle: bundle
    ) }
    static var fixedScreenshotIntervalDescription: String { String(
        localized: "Dahlia checks the screen for changes at this interval.",
        bundle: bundle
    ) }
    static var screenshotChangeThreshold: String { String(localized: "Screenshot Change Threshold", bundle: bundle) }
    static var adaptiveScreenshotChangeThresholdDescription: String { String(
        localized: "Save a new screenshot when at least this much of the screen differs from every recent screenshot, ignoring moving areas such as camera video.",
        bundle: bundle
    ) }
    static var fixedScreenshotChangeThresholdDescription: String { String(
        localized: "Save a new screenshot when at least this much of the screen changes.",
        bundle: bundle
    ) }
    static var sharedContent: String { String(localized: "Shared Content", bundle: bundle) }
    static var detectScreenshotChangesInSharedContentOnly: String { String(
        localized: "Detect Changes in Shared Content Only",
        bundle: bundle
    ) }
    static var sharedContentChangeDetectionDescription: String { String(
        localized: "Ignore changes outside detected slides or shared screens.",
        bundle: bundle
    ) }
    static var selectMeetingWindowForScreenshots: String { String(localized: "Select Meeting Window Automatically", bundle: bundle) }
    static var selectMeetingWindowForScreenshotsDescription: String { String(
        localized: "When you join a meeting and start recording together, capture the window that opened the meeting link.",
        bundle: bundle
    ) }
    static var saveSharedContentOnly: String { String(localized: "Crop to Shared Content", bundle: bundle) }
    static var saveSharedContentOnlyDescription: String { String(
        localized: "Keep the original screenshot and record the detected slide or shared-screen region to crop when viewing or summarizing.",
        bundle: bundle
    ) }
    static var sharedContentDetectionFallbackDescription: String { String(
        localized: "When shared content cannot be detected reliably, Dahlia uses the entire selected screen or window.",
        bundle: bundle
    ) }
    static func seconds(_ count: Int) -> String { String(localized: "\(count) seconds", bundle: bundle) }
    static func percent(_ count: Int) -> String { String(localized: "\(count)%", bundle: bundle) }
    static var liveSubtitles: String { String(localized: "Live Subtitles", bundle: bundle) }
    static var subtitles: String { String(localized: "Subtitles", bundle: bundle) }
    static var liveSubtitlesOnStatus: String { String(localized: "Live subtitles on", bundle: bundle) }
    static var liveSubtitlesOffStatus: String { String(localized: "Live subtitles off", bundle: bundle) }
    static var liveSubtitleOverlayToggleDescription: String { String(
        localized: "Show live subtitles when recording starts.",
        bundle: bundle
    ) }
    static var liveSubtitleOverlayDescription: String { String(
        localized: "Show speech as subtitles during recording. The final transcript is created separately after recording stops.",
        bundle: bundle
    ) }

    static var includeMicrophone: String { String(localized: "Include Microphone", bundle: bundle) }
    static var liveSubtitleMicrophoneDescription: String { String(
        localized: "Include microphone input in live subtitles. This does not change recorded audio or the final transcript.",
        bundle: bundle
    ) }
    static var liveSubtitleOverlaySegmentCount: String { String(localized: "Overlay Segment Count", bundle: bundle) }
    static var liveSubtitleOverlaySegmentCountDescription: String { String(
        localized: "Choose how many recent transcript segments are visible at once in the live subtitle overlay.",
        bundle: bundle
    ) }
    static var liveSubtitleConversionFailed: String { String(
        localized: "Live subtitles stopped because the audio format could not be converted.",
        bundle: bundle
    ) }
}
