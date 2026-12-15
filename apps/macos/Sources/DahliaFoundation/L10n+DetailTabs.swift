import Foundation

public extension L10n {

    // MARK: - Detail Tabs

    static var summaryVersion: String { String(localized: "Version", bundle: bundle) }
    static var summaryPromoteVersion: String { String(localized: "Make this version current", bundle: bundle) }
    static var summaryCurrentVersion: String { String(localized: "Current", bundle: bundle) }
    static var summaryReadOnlyVersion: String { String(localized: "Previous version (read-only)", bundle: bundle) }
    static var summaryGenerationDetails: String { String(localized: "Generation details", bundle: bundle) }
    static var summaryGenerationDetailsUnavailable: String {
        String(localized: "Generation details are unavailable for this version.", bundle: bundle)
    }

    static var summaryRequestedModel: String { String(localized: "Requested model", bundle: bundle) }
    static var summaryResponseModel: String { String(localized: "Response model", bundle: bundle) }
    static var summary: String { String(localized: "Summary", bundle: bundle) }
    static var notes: String { String(localized: "Notes", bundle: bundle) }
    static var documentKeepLocal: String { String(localized: "document.keepLocal", bundle: bundle) }
    static var documentRecoveryTitle: String { String(localized: "document.recovery.title", bundle: bundle) }
    static var documentRecoveryEmpty: String { String(localized: "document.recovery.empty", bundle: bundle) }
    static var documentHistoryPrevious: String { String(localized: "documentHistoryPrevious", bundle: bundle) }
    static var documentHistoryNext: String { String(localized: "documentHistoryNext", bundle: bundle) }
    static var documentHistoryFullText: String { String(localized: "documentHistoryFullText", bundle: bundle) }
    static var documentRestore: String { String(localized: "document.restore", bundle: bundle) }
    static var documentSaveFailed: String { String(localized: "documentSaveFailed", bundle: bundle) }
    static var documentUnsupportedSchema: String { String(localized: "documentUnsupportedSchema", bundle: bundle) }
    static var documentTooLarge: String { String(localized: "documentTooLarge", bundle: bundle) }
    static var documentPrivateLegacy: String { String(localized: "documentPrivateLegacy", bundle: bundle) }
    static var notesPlaceholder: String { String(localized: "NotesPlaceholder", bundle: bundle) }
    static var screenshots: String { String(localized: "Screenshots", bundle: bundle) }
    static var transcript: String { String(localized: "Transcript", bundle: bundle) }
    static var canvas: String { String(localized: "Canvas", bundle: bundle) }
    static var canvasWindow: String { String(localized: "canvas.window", bundle: bundle) }
    static var openCanvasWindow: String { String(localized: "canvas.openWindow", bundle: bundle) }
    static var copyCanvasLink: String { String(localized: "canvas.copyLink", bundle: bundle) }
    static var canvasReadFailed: String { String(localized: "canvas.readFailed", bundle: bundle) }
    static var canvasUnavailable: String { String(localized: "canvas.unavailable", bundle: bundle) }
    static var slides: String { String(localized: "slides", bundle: bundle) }
    static var slidesWindow: String { String(localized: "slides.window", bundle: bundle) }
    static var copySlidesLink: String { String(localized: "slides.copyLink", bundle: bundle) }
    static var slidesUnavailable: String { String(localized: "slides.unavailable", bundle: bundle) }
    static var artifacts: String { String(localized: "artifacts", bundle: bundle) }
    static var artifactsBeta: String { String(localized: "artifacts.beta", bundle: bundle) }
    static var artifactsBetaDescription: String { String(localized: "artifacts.beta.description", bundle: bundle) }
    static var betaFeatures: String { String(localized: "settings.beta", bundle: bundle) }
    static var recentArtifacts: String { String(localized: "artifacts.recent", bundle: bundle) }
    static var searchArtifacts: String { String(localized: "artifacts.search", bundle: bundle) }
    static var artifactOptions: String { String(localized: "artifacts.options", bundle: bundle) }
    static var noArtifactsYet: String { String(localized: "artifacts.empty", bundle: bundle) }
    static var noArtifactsDescription: String { String(localized: "artifacts.empty.description", bundle: bundle) }
    static var noArtifactsMatchFilter: String { String(localized: "artifacts.noMatch", bundle: bundle) }
    static var noMeetingArtifacts: String { String(localized: "artifacts.meeting.empty", bundle: bundle) }
    static var pages: String { String(localized: "artifacts.pages", bundle: bundle) }
    static var untitledSlides: String { String(localized: "slides.untitled", bundle: bundle) }
    static var deleteSlides: String { String(localized: "slides.delete", bundle: bundle) }
    static var deleteSlidesConfirmation: String { String(localized: "slides.delete.confirmation", bundle: bundle) }
    static var deleteSlidesWarning: String { String(localized: "slides.delete.warning", bundle: bundle) }
    static func slidesPageCount(_ count: Int) -> String {
        String(format: String(localized: "slides.pageCount", bundle: bundle), locale: .current, count)
    }

    static var noCanvasYet: String { String(localized: "canvas.empty.title", bundle: bundle) }
    static var noCanvasDescription: String { String(localized: "canvas.empty.description", bundle: bundle) }
    static var createCanvas: String { String(localized: "canvas.create", bundle: bundle) }
    static var createCanvasPrompt: String { String(localized: "canvas.createPrompt", bundle: bundle) }
    static var liveCanvas: String { String(localized: "canvas.live", bundle: bundle) }
    static var spokenLanguage: String { String(localized: "recording.spokenLanguage", bundle: bundle) }
    static var spokenLanguageHelp: String { String(localized: "recording.spokenLanguage.help", bundle: bundle) }
    static var screenSourceHelp: String { String(localized: "recording.screen.help", bundle: bundle) }
    static var liveSubtitlesHelp: String { String(localized: "recording.subtitles.help", bundle: bundle) }
    static var recordingLive: String { String(localized: "recording.live", bundle: bundle) }
    static var liveCanvasHelp: String { String(localized: "canvas.live.help", bundle: bundle) }
    static var liveCanvasNextRecording: String { String(localized: "canvas.live.nextRecording", bundle: bundle) }
    static var liveCanvasFailed: String { String(localized: "canvas.live.failed", bundle: bundle) }
    static var liveCanvasStart: String { String(localized: "canvas.live.start", bundle: bundle) }
    static var liveCanvasPrompt: String { String(localized: "canvas.live.prompt", bundle: bundle) }
    static var liveCanvasReceiving: String { String(localized: "canvas.live.receiving", bundle: bundle) }
    static var liveCanvasStop: String { String(localized: "canvas.live.stop", bundle: bundle) }
    static var liveCanvasRecordingStopped: String { String(localized: "canvas.live.recordingStopped", bundle: bundle) }
    static var liveCanvasDraftNote: String { String(localized: "canvas.live.draftNote", bundle: bundle) }

    static func liveCanvasReceivedSpeech(_ count: Int) -> String {
        String(format: String(localized: "canvas.live.receivedSpeech", bundle: bundle), locale: .current, count)
    }

    static func liveCanvasReceivedScreenshots(_ count: Int) -> String {
        String(format: String(localized: "canvas.live.receivedScreenshots", bundle: bundle), locale: .current, count)
    }

    static var deleteCanvas: String { String(localized: "canvas.delete", bundle: bundle) }
    static var deleteCanvasConfirmation: String { String(localized: "canvas.delete.confirmation", bundle: bundle) }
    static var deleteCanvasWarning: String { String(localized: "canvas.delete.warning", bundle: bundle) }
    static var transcriptEmpty: String { String(localized: "No transcript yet.", bundle: bundle) }
    static func transcriptLoadFailed(_ reason: String) -> String {
        String(localized: "Some transcript could not be loaded: \(reason)", bundle: bundle)
    }

    static var newerTranscriptAvailable: String { String(localized: "New transcript available", bundle: bundle) }
    static var batchTranscriptionAwaitingConfirmation: String { String(
        localized: "Audio is ready. Confirm the transcription language to start.",
        bundle: bundle
    ) }
    static var reviewBatchTranscription: String { String(localized: "Review and Start", bundle: bundle) }
    static var batchTranscriptionQueued: String { String(localized: "Waiting to transcribe the recording…", bundle: bundle) }
    static var batchTranscriptionRunning: String { String(localized: "Creating a high-accuracy transcript…", bundle: bundle) }
    static var batchTranscriptionInterrupted: String { String(
        localized: "Transcription was interrupted. The recording is safe and ready to resume.",
        bundle: bundle
    ) }
    static var batchTranscriptionRecoveryFailedTitle: String {
        String(localized: "Could not recover interrupted transcriptions", bundle: bundle)
    }

    static var resumeBatchTranscription: String { String(localized: "Resume Transcription", bundle: bundle) }
    static func batchTranscriptionFileProgress(completed: Int, total: Int) -> String {
        String(localized: "Files completed: \(completed) of \(total)", bundle: bundle)
    }

    static func batchTranscriptionFailed(_ reason: String) -> String {
        String(localized: "Batch transcription failed: \(reason)", bundle: bundle)
    }

    static var retryBatchTranscription: String { String(localized: "Retry Batch Transcription", bundle: bundle) }
    static var keepCurrentTranscript: String { String(localized: "Keep Current Transcript", bundle: bundle) }
    static var retranscribe: String { String(localized: "Retranscribe", bundle: bundle) }
    static var batchTranscriptionConfirmationTitle: String { String(localized: "Start batch transcription?", bundle: bundle) }
    static var batchTranscriptionConfirmationDescription: String { String(
        localized: "Choose a transcription language. Audio is kept until transcription succeeds.",
        bundle: bundle
    ) }
    static var batchRetranscriptionConfirmationTitle: String { String(localized: "Retranscribe the saved recording?", bundle: bundle) }
    static var batchRetranscriptionConfirmationDescription: String { String(
        localized: "The current transcript remains available while processing and is replaced only after retranscription succeeds.",
        bundle: bundle
    ) }
    static var automaticDetectionMultilingualTitle: String { String(
        localized: "Multilingual meetings",
        bundle: bundle
    ) }
    static var automaticDetectionMultilingualDescription: String { String(
        localized: "Detects the language of each recording, allowing transcription when multiple languages are used.",
        bundle: bundle
    ) }
    static var automaticDetectionLanguagesTitle: String { String(
        localized: "Languages to detect",
        bundle: bundle
    ) }
    static var noAutomaticLanguageCandidates: String { String(
        localized: "Select at least one WhisperKit-supported language in Settings before using Auto.",
        bundle: bundle
    ) }
    static var automaticDetectionProcessingTimeTitle: String { String(
        localized: "Processing time",
        bundle: bundle
    ) }
    static var automaticDetectionProcessingTimeDescription: String { String(
        localized: """
        Language detection makes transcription take longer. \
        If the language cannot be determined, the recording is transcribed as English.
        """,
        bundle: bundle
    ) }
    static var batchLanguageModelPreparationFailed: String { String(
        localized: "Could not prepare the language detection model. Check your network connection and try again.",
        bundle: bundle
    ) }
    static var batchLanguageDetectionAudioLoadingFailed: String { String(
        localized: "Could not read the recording for language detection. Try again.",
        bundle: bundle
    ) }
    static var batchLanguageDetectionFailed: String { String(
        localized: "Could not detect the recording language. Try again.",
        bundle: bundle
    ) }

    static func batchDetectedLanguageUnsupported(_ languageIdentifier: String) -> String {
        String(localized: "The detected language is not supported for transcription: \(languageIdentifier)", bundle: bundle)
    }

    static var generateSummaryAfterBatchTranscription: String { String(
        localized: "Generate Summary After Transcription",
        bundle: bundle
    ) }
    static var generateSummaryAfterBatchTranscriptionDescription: String { String(
        localized: "Automatically generate a summary when batch transcription succeeds.",
        bundle: bundle
    ) }
    static var summaryAndExport: String { String(localized: "Summary and Export", bundle: bundle) }
    static var project: String { String(localized: "Project", bundle: bundle) }
    static var summaryGenerationConfirmationTitle: String { String(localized: "Generate this summary?", bundle: bundle) }
    static var summaryGenerationConfirmationDescription: String { String(
        localized: "Review the context and export options before generating the summary.",
        bundle: bundle
    ) }
    static var summaryGenerationSource: String { String(localized: "summary.source.title", bundle: bundle) }
    static var summarySourceTranscriptDescription: String { String(
        localized: "summary.source.transcript.description",
        bundle: bundle
    ) }
    static var summarySourceChecking: String { String(localized: "summary.source.checking", bundle: bundle) }
    static var summarySourceCheckFailed: String { String(localized: "summary.source.checkFailed", bundle: bundle) }
    static var summarySourceTranscriptUnavailable: String { String(
        localized: "summary.source.transcript.unavailable",
        bundle: bundle
    ) }
    static var regenerateSummaries: String { String(localized: "Regenerate Summaries", bundle: bundle) }
    static var regenerateSelectedSummariesConfirmationTitle: String { String(
        localized: "Regenerate selected summaries?",
        bundle: bundle
    ) }
    static var regenerateSelectedSummariesConfirmationDescription: String { String(
        localized: "Each selected meeting is regenerated independently. Existing summaries are replaced only after generation succeeds.",
        bundle: bundle
    ) }
    static var exportBatchSummaryToWorkspace: String { String(
        localized: "Export Summary to Workspace",
        bundle: bundle
    ) }
    static var exportBatchSummaryToWorkspaceDescription: String { String(
        localized: "Write the generated summary and related files to the current Workspace.",
        bundle: bundle
    ) }
    static var later: String { String(localized: "Later", bundle: bundle) }
    static var discardFailedBatchRecording: String { String(localized: "Discard Failed Recording", bundle: bundle) }
    static var discardFailedBatchRecordingConfirmation: String { String(localized: "Discard this failed recording?", bundle: bundle) }
    static var discardFailedBatchRecordingDescription: String { String(
        localized: "The untranscribed audio will be deleted. Existing transcript content will be kept.",
        bundle: bundle
    ) }
    static var cancel: String { String(localized: "Cancel", bundle: bundle) }
    static func batchAudioWriteFailed(_ reason: String) -> String {
        String(localized: "Could not save the recording: \(reason)", bundle: bundle)
    }

    static var terminationPersistenceFailedTitle: String {
        String(localized: "Dahlia could not quit", bundle: bundle)
    }

    static var recordingPersistenceRetryFailed: String {
        String(localized: "The recording could not be saved. Dahlia will remain open so you can try again.", bundle: bundle)
    }

    static var batchAudioFormatUnavailable: String { String(localized: "No compatible audio format is available.", bundle: bundle) }
    static var batchRecordingAudioUnavailable: String {
        String(localized: "Recording audio is incomplete and cannot be transcribed.", bundle: bundle)
    }

    static var batchAudioRangeInvalid: String { String(localized: "The recorded audio range is invalid or damaged.", bundle: bundle) }
    static var batchAnalysisDidNotAdvance: String { String(localized: "Speech analysis could not read the recorded audio.", bundle: bundle) }

    static func batchAnalysisStalled(minutes: Int) -> String {
        let duration = localizedCount(minutes, singular: "%lld minute", plural: "%lld minutes")
        return String(
            format: String(
                localized: "Batch transcription stopped because Apple Speech made no progress for %@. The recording audio was kept for retry.",
                bundle: bundle
            ),
            duration
        )
    }
}
