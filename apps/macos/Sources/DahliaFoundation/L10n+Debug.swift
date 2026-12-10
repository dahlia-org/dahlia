import Foundation

public extension L10n {

    // MARK: - Debug

    static var audioRecognitionTest: String { String(localized: "Microphone & Speech Recognition Test", bundle: bundle) }
    static var audioRecognitionTestDescription: String { String(
        localized: "Test microphone input and speech recognition without creating a recording.",
        bundle: bundle
    ) }
    static var coreAudioRawDescription: String { String(
        localized: "Captures raw microphone PCM directly through input-only CoreAudio HAL without voice processing or ScreenCaptureKit.",
        bundle: bundle
    ) }
    static var coreAudioAutomaticDescription: String { String(
        localized: """
        The test uses input-only CoreAudio HAL raw input and automatically enables echo cancellation for the built-in \
        microphone or when enabled for external microphones in Transcription settings.
        """,
        bundle: bundle
    ) }
    static var coreAudioEchoCancellationDescription: String { String(
        localized: """
        Captures raw microphone PCM through input-only CoreAudio HAL and system audio through a CoreAudio Process Tap, \
        then uses the system audio as the WebRTC AEC3 reference to remove speaker echo.
        """,
        bundle: bundle
    ) }
    static var coreAudioRawFallbackDescription: String { String(
        localized: "Echo cancellation became unavailable, so the test is continuing with raw microphone audio.",
        bundle: bundle
    ) }
    static var openAudioRecognitionTest: String { String(localized: "Open Test…", bundle: bundle) }
    static var audioProcessActivityMonitor: String { String(localized: "Audio Process Activity Monitor", bundle: bundle) }
    static var audioProcessActivityMonitorDescription: String { String(
        localized: "Logs CoreAudio process input and output activity for diagnosing meeting detection.",
        bundle: bundle
    ) }
    static var startAudioProcessActivityMonitor: String { String(localized: "Start Monitoring", bundle: bundle) }
    static var stopAudioProcessActivityMonitor: String { String(localized: "Stop Monitoring", bundle: bundle) }
    static var applicationLogs: String { String(localized: "Application Logs", bundle: bundle) }
    static var openApplicationLogs: String { String(localized: "Open Logs…", bundle: bundle) }
    static var applicationLogsDescription: String { String(
        localized: "View recent Dahlia logs, including earlier app sessions.",
        bundle: bundle
    ) }
    static var applicationLogsUnavailable: String { String(localized: "Logs Unavailable", bundle: bundle) }
    static var noApplicationLogs: String { String(localized: "No Logs", bundle: bundle) }
    static var noApplicationLogsDescription: String { String(
        localized: "New logs appear here automatically.",
        bundle: bundle
    ) }
    static var searchApplicationLogs: String { String(localized: "Search logs…", bundle: bundle) }
    static var refreshApplicationLogs: String { String(localized: "Refresh Logs", bundle: bundle) }
    static var followLatestApplicationLogs: String { String(localized: "Follow Latest Logs", bundle: bundle) }
    static var copyDisplayedLogs: String { String(localized: "Copy Displayed Logs", bundle: bundle) }
    static var microphoneCaptureLog: String { String(localized: "Microphone Capture Log", bundle: bundle) }
    static var microphoneCaptureLogDescription: String { String(
        localized: "Shows the startup sequence for the latest audio test or recording. Diagnostic tests may store temporary comparison audio.",
        bundle: bundle
    ) }
    static var microphoneCaptureRecording: String { String(localized: "App Recording", bundle: bundle) }
    static var microphoneCaptureAudioTest: String { String(localized: "Audio Test", bundle: bundle) }

    static func microphoneCaptureStage(_ stage: MicrophoneCaptureDiagnosticStage) -> String {
        String(localized: String.LocalizationValue(stage.rawValue), bundle: bundle)
    }

    static var startAudioRecognitionTest: String { String(localized: "Start Test", bundle: bundle) }
    static var stopAudioRecognitionTest: String { String(localized: "Stop Test", bundle: bundle) }
    static var stopRecordingBeforeAudioTest: String { String(
        localized: "Stop the current recording before starting an audio test.",
        bundle: bundle
    ) }
    static var audioRecognitionTestStatus: String { String(localized: "Test Status", bundle: bundle) }
    static var inputLevel: String { String(localized: "Input Level", bundle: bundle) }
    static var rawInputLevel: String { String(localized: "Raw Input Level", bundle: bundle) }
    static var processedInputLevel: String { String(localized: "Processed Input Level", bundle: bundle) }
    static var referenceInputLevel: String { String(localized: "System Audio Reference Level", bundle: bundle) }
    static var audioBuffers: String { String(localized: "Audio Buffers", bundle: bundle) }
    static var referenceAudioBuffers: String { String(localized: "Reference Audio Buffers", bundle: bundle) }
    static func inputChannel(_ channel: Int) -> String { String(localized: "Input Channel \(channel)", bundle: bundle) }
    static var hardwareFormat: String { String(localized: "Hardware Format", bundle: bundle) }
    static var inputFormat: String { String(localized: "Input Format", bundle: bundle) }
    static var recognitionFormat: String { String(localized: "Recognition Format", bundle: bundle) }
    static var processingLatency: String { String(localized: "Processing Latency", bundle: bundle) }
    static var echoCancellationDelay: String { String(localized: "Estimated Echo Delay", bundle: bundle) }
    static var echoCancellationERLE: String { String(localized: "Echo Reduction (ERLE)", bundle: bundle) }
    static var residualEchoLikelihood: String { String(localized: "Residual Echo Likelihood", bundle: bundle) }
    static var streamDelayHint: String { String(localized: "AEC Stream Delay Hint", bundle: bundle) }
    static var presentationTimeDelta: String { String(localized: "Capture − Reference PTS", bundle: bundle) }
    static var referenceCallbackLatency: String { String(localized: "Reference Callback Latency", bundle: bundle) }
    static var captureCallbackLatency: String { String(localized: "Capture Callback Latency", bundle: bundle) }
    static var renderFrameLead: String { String(localized: "Render Frame Lead", bundle: bundle) }
    static var referenceAudioFrames: String { String(localized: "Reference Audio Frames", bundle: bundle) }
    static var captureAudioFrames: String { String(localized: "Capture Audio Frames", bundle: bundle) }
    static var captureWithoutReferenceFrames: String { String(
        localized: "Capture Frames Without Aligned Reference",
        bundle: bundle
    ) }
    static var notAvailable: String { String(localized: "Not available", bundle: bundle) }
    static var diagnosticAudioOutput: String { String(localized: "Diagnostic Audio Output", bundle: bundle) }
    static var temporaryAudioFolder: String { String(localized: "Temporary Audio Folder", bundle: bundle) }
    static var showTemporaryAudioInFinder: String { String(localized: "Show Temporary Audio in Finder", bundle: bundle) }
    static var rawDiagnosticAudioOutputDescription: String { String(
        localized: "Raw microphone audio is stored as a temporary CAF file and is not added to recordings.",
        bundle: bundle
    ) }
    static var echoCancellationDiagnosticAudioOutputDescription: String { String(
        localized: """
        Raw, system-audio reference, and processed CAF files are stored in a temporary folder for comparison and are \
        not added to recordings.
        """,
        bundle: bundle
    ) }
    static var recognizedText: String { String(localized: "Recognized Text", bundle: bundle) }
    static var speakIntoSelectedMicrophone: String { String(localized: "Speak into the selected microphone.", bundle: bundle) }
    static var preparingAudioRecognitionTest: String { String(localized: "Preparing speech recognition…", bundle: bundle) }
    static var audioRecognitionTestListening: String { String(localized: "Listening", bundle: bundle) }
    static var audioRecognitionTestStopped: String { String(localized: "Stopped", bundle: bundle) }
}
