import DahliaFoundation
import Foundation

package extension AppPreferences {

    // MARK: - 音声認識設定

    var transcriptionLocale: String {
        get { preferences.value(for: PreferenceKeys.transcriptionLocale, default: Locale.current.identifier) }
        set { preferences.set(newValue, for: PreferenceKeys.transcriptionLocale) }
    }

    var automaticTranscriptionLanguageDetectionEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.automaticTranscriptionLanguageDetectionEnabled, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.automaticTranscriptionLanguageDetectionEnabled) }
    }

    var liveSubtitleLocale: String {
        get { preferences.value(for: PreferenceKeys.liveSubtitleLocale, default: Locale.current.identifier) }
        set { preferences.set(newValue, for: PreferenceKeys.liveSubtitleLocale) }
    }

    var forceEchoCancellationForExternalMicrophone: Bool {
        get { preferences.value(for: PreferenceKeys.forceEchoCancellationForExternalMicrophone, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.forceEchoCancellationForExternalMicrophone) }
    }

    var batchTranscriptionStallTimeoutRawValue: Int {
        get { preferences.value(
            for: PreferenceKeys.batchTranscriptionStallTimeoutRawValue,
            default: BatchTranscriptionStallTimeout.defaultValue.rawValue
        ) }
        set { preferences.set(newValue, for: PreferenceKeys.batchTranscriptionStallTimeoutRawValue) }
    }

    var batchAudioRetentionPeriodRawValue: Int {
        get { preferences.value(for: PreferenceKeys.batchAudioRetentionPeriodRawValue, default: BatchAudioRetentionPeriod.defaultValue.rawValue) }
        set { preferences.set(newValue, for: PreferenceKeys.batchAudioRetentionPeriodRawValue) }
    }

    var generateSummaryAfterBatchTranscription: Bool {
        get { preferences.value(for: PreferenceKeys.generateSummaryAfterBatchTranscription, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.generateSummaryAfterBatchTranscription) }
    }

    var exportBatchSummaryToWorkspace: Bool {
        get { preferences.value(for: PreferenceKeys.exportBatchSummaryToWorkspace, default: true) }
        set { preferences.set(newValue, for: PreferenceKeys.exportBatchSummaryToWorkspace) }
    }

    var liveSubtitleTranslationEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.liveSubtitleTranslationEnabled, default: true) }
        set { preferences.set(newValue, for: PreferenceKeys.liveSubtitleTranslationEnabled) }
    }

    var liveSubtitleTranslationTargetLanguage: String {
        get { preferences.value(for: PreferenceKeys.liveSubtitleTranslationTargetLanguage, default: TranscriptTranslationLanguage.defaultIdentifier) }
        set { preferences.set(newValue, for: PreferenceKeys.liveSubtitleTranslationTargetLanguage) }
    }

    var liveSubtitleOverlayEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.liveSubtitleOverlayEnabled, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.liveSubtitleOverlayEnabled) }
    }

    /// A recording started with this on saves speech while it records and hands it to a chat that draws the Canvas.
    var liveCanvasEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.liveCanvasEnabled, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.liveCanvasEnabled) }
    }

    /// Beta: shows artifacts (the Artifacts page, the Workspace page's section, and the meeting tab). The MCP tools work either way.
    var artifactsBetaEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.artifactsBetaEnabled, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.artifactsBetaEnabled) }
    }

    var liveSubtitleOverlaySegmentCount: Int {
        get { preferences.value(for: PreferenceKeys.liveSubtitleOverlaySegmentCount, default: 2) }
        set { preferences.set(newValue, for: PreferenceKeys.liveSubtitleOverlaySegmentCount) }
    }

    var liveSubtitleSourceModeRawValue: String {
        get { preferences.value(for: PreferenceKeys.liveSubtitleSourceModeRawValue, default: LiveSubtitleSourceMode.defaultMode.rawValue) }
        set { preferences.set(newValue, for: PreferenceKeys.liveSubtitleSourceModeRawValue) }
    }

    var storedAutomaticScreenshotIntervalSeconds: Int {
        get { preferences.value(
            for: PreferenceKeys.storedAutomaticScreenshotIntervalSeconds,
            default: Self.defaultAutomaticScreenshotIntervalSeconds
        ) }
        set { preferences.set(newValue, for: PreferenceKeys.storedAutomaticScreenshotIntervalSeconds) }
    }

    var automaticScreenshotAdaptiveIntervalEnabled: Bool {
        get { preferences.value(for: PreferenceKeys.automaticScreenshotAdaptiveIntervalEnabled, default: true) }
        set { preferences.set(newValue, for: PreferenceKeys.automaticScreenshotAdaptiveIntervalEnabled) }
    }

    var storedAutomaticScreenshotChangeThresholdPercent: Int {
        get { preferences.value(
            for: PreferenceKeys.storedAutomaticScreenshotChangeThresholdPercent,
            default: Self.defaultAutomaticScreenshotChangeThresholdPercent
        ) }
        set { preferences.set(newValue, for: PreferenceKeys.storedAutomaticScreenshotChangeThresholdPercent) }
    }

    var automaticScreenshotDetectChangesInSharedRegionOnly: Bool {
        get { preferences.value(for: PreferenceKeys.automaticScreenshotDetectChangesInSharedRegionOnly, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.automaticScreenshotDetectChangesInSharedRegionOnly) }
    }

    var automaticScreenshotCropToSharedRegion: Bool {
        get { preferences.value(for: PreferenceKeys.automaticScreenshotCropToSharedRegion, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.automaticScreenshotCropToSharedRegion) }
    }

    var automaticScreenshotSelectsMeetingWindow: Bool {
        get { preferences.value(for: PreferenceKeys.automaticScreenshotSelectsMeetingWindow, default: false) }
        set { preferences.set(newValue, for: PreferenceKeys.automaticScreenshotSelectsMeetingWindow) }
    }

    var batchTranscriptionStallTimeout: BatchTranscriptionStallTimeout {
        get { BatchTranscriptionStallTimeout.resolved(rawValue: batchTranscriptionStallTimeoutRawValue) }
        set { batchTranscriptionStallTimeoutRawValue = newValue.rawValue }
    }

    var batchAudioRetentionPeriod: BatchAudioRetentionPeriod {
        get { BatchAudioRetentionPeriod.resolved(rawValue: batchAudioRetentionPeriodRawValue) }
        set { batchAudioRetentionPeriodRawValue = newValue.rawValue }
    }

    func batchSummaryGenerationOptions() -> SummaryGenerationOptions {
        SummaryGenerationOptions(
            exportOptions: SummaryExportOptions(exportsToWorkspace: exportBatchSummaryToWorkspace)
        )
    }

    var automaticScreenshotIntervalSeconds: Int {
        get {
            Self.normalizedOption(
                storedAutomaticScreenshotIntervalSeconds,
                options: Self.automaticScreenshotIntervalOptions,
                defaultValue: Self.defaultAutomaticScreenshotIntervalSeconds
            )
        }
        set {
            storedAutomaticScreenshotIntervalSeconds = Self.normalizedOption(
                newValue,
                options: Self.automaticScreenshotIntervalOptions,
                defaultValue: Self.defaultAutomaticScreenshotIntervalSeconds
            )
        }
    }

    var automaticScreenshotChangeThresholdPercent: Int {
        get {
            Self.normalizedOption(
                storedAutomaticScreenshotChangeThresholdPercent,
                options: Self.automaticScreenshotChangeThresholdPercentOptions,
                defaultValue: Self.defaultAutomaticScreenshotChangeThresholdPercent
            )
        }
        set {
            storedAutomaticScreenshotChangeThresholdPercent = Self.normalizedOption(
                newValue,
                options: Self.automaticScreenshotChangeThresholdPercentOptions,
                defaultValue: Self.defaultAutomaticScreenshotChangeThresholdPercent
            )
        }
    }

    var automaticScreenshotChangeThresholdRatio: Double {
        Double(automaticScreenshotChangeThresholdPercent) / 100.0
    }

    var liveSubtitleSourceMode: LiveSubtitleSourceMode {
        get { LiveSubtitleSourceMode(storedRawValue: liveSubtitleSourceModeRawValue) }
        set { liveSubtitleSourceModeRawValue = newValue.rawValue }
    }

    var includesMicrophoneInLiveSubtitles: Bool {
        get { liveSubtitleSourceMode.includesMicrophone }
        set { liveSubtitleSourceMode = LiveSubtitleSourceMode(includesMicrophone: newValue) }
    }

    var isLiveSubtitleTranslationEffectivelyEnabled: Bool {
        let liveRecognitionLocale = liveSubtitleLocale
        return liveSubtitleTranslationEnabled && TranscriptTranslationLanguage.shouldTranslate(
            transcriptionLocaleIdentifier: liveRecognitionLocale,
            targetLanguageIdentifier: liveSubtitleTranslationTargetLanguage
        )
    }

}
