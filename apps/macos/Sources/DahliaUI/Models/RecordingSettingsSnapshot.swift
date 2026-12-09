import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow

/// Only changes to these inputs can reconfigure an active recording.
@MainActor
package struct RecordingSettingsSnapshot {
    package struct Screenshots: Equatable {
        package let interval: Int
        package let adaptive: Bool
        package let threshold: Double
        package let detectsSharedRegion: Bool
        package let cropsSharedRegion: Bool

        package init(interval: Int, adaptive: Bool, threshold: Double, detectsSharedRegion: Bool, cropsSharedRegion: Bool) {
            self.interval = interval
            self.adaptive = adaptive
            self.threshold = threshold
            self.detectsSharedRegion = detectsSharedRegion
            self.cropsSharedRegion = cropsSharedRegion
        }
    }

    package let languages: [String]
    package let transcriptionLocale: String
    package let liveSubtitleLocale: String
    package let overlayEnabled: Bool
    package let retention: BatchAudioRetentionPeriod
    package let screenshots: Screenshots

    package init(settings: AppSettings) {
        languages = settings.enabledLanguageIdentifiers.sorted() + [settings.appLanguageScopeRawValue]
        transcriptionLocale = settings.transcriptionLocale
        liveSubtitleLocale = settings.liveSubtitleLocale
        overlayEnabled = settings.liveSubtitleOverlayEnabled
        retention = settings.batchAudioRetentionPeriod
        screenshots = Screenshots(
            interval: settings.automaticScreenshotIntervalSeconds,
            adaptive: settings.automaticScreenshotAdaptiveIntervalEnabled,
            threshold: settings.automaticScreenshotChangeThresholdRatio,
            detectsSharedRegion: settings.automaticScreenshotDetectChangesInSharedRegionOnly,
            cropsSharedRegion: settings.automaticScreenshotCropToSharedRegion
        )
    }
}
