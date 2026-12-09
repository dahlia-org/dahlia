import DahliaFoundation
import Foundation

// MARK: - UserDefaults KVO キーパス

package extension UserDefaults {
    /// NOTE: KVO を正しく動作させるため、プロパティ名を UserDefaults キー名と一致させる
    /// Falls back to `AppSettings`' default, so observers follow an account switch that clears the key.
    @objc dynamic var transcriptionLocale: String {
        string(forKey: AppPreferences.transcriptionLocaleUserDefaultsKey) ?? Locale.current.identifier
    }

    @objc dynamic var liveSubtitleLocale: String {
        string(forKey: AppPreferences.liveSubtitleLocaleUserDefaultsKey) ?? Locale.current.identifier
    }

    @objc dynamic var batchAudioRetentionPeriodDays: Int {
        object(forKey: AppPreferences.batchAudioRetentionPeriodUserDefaultsKey) as? Int
            ?? BatchAudioRetentionPeriod.defaultValue.rawValue
    }

    @objc dynamic var enabledLanguageIdentifiers: String? {
        string(forKey: AppPreferences.enabledLanguageIdentifiersUserDefaultsKey)
    }

    @objc dynamic var appLanguageScope: String? {
        string(forKey: AppPreferences.appLanguageScopeUserDefaultsKey)
    }

    @objc dynamic var transcriptTranslationEnabled: Bool {
        object(forKey: AppPreferences.liveSubtitleTranslationEnabledKey) as? Bool ?? true
    }

    @objc dynamic var transcriptTranslationTargetLanguage: String? {
        string(forKey: AppPreferences.liveSubtitleTranslationTargetLanguageKey)
    }

    @objc dynamic var liveSubtitleOverlayEnabled: Bool {
        bool(forKey: "liveSubtitleOverlayEnabled")
    }

    @objc dynamic var liveSubtitleOverlaySegmentCount: Int {
        object(forKey: "liveSubtitleOverlaySegmentCount") as? Int ?? 2
    }

    @objc dynamic var liveSubtitleSourceMode: String? {
        string(forKey: "liveSubtitleSourceMode")
    }

    @objc dynamic var automaticScreenshotIntervalSeconds: Int {
        object(forKey: AppPreferences.automaticScreenshotIntervalSecondsUserDefaultsKey) as? Int
            ?? AppPreferences.defaultAutomaticScreenshotIntervalSeconds
    }

    @objc dynamic var automaticScreenshotAdaptiveIntervalEnabled: Bool {
        object(forKey: AppPreferences.automaticScreenshotAdaptiveIntervalKey) as? Bool ?? true
    }

    @objc dynamic var automaticScreenshotChangeThresholdPercent: Int {
        object(forKey: AppPreferences.automaticScreenshotChangeThresholdPercentUserDefaultsKey) as? Int
            ?? AppPreferences.defaultAutomaticScreenshotChangeThresholdPercent
    }

    @objc dynamic var automaticScreenshotDetectChangesInSharedRegionOnly: Bool {
        bool(forKey: AppPreferences.automaticScreenshotSharedRegionDetectionKey)
    }

    @objc dynamic var automaticScreenshotCropToSharedRegion: Bool {
        bool(forKey: AppPreferences.automaticScreenshotSharedRegionCropKey)
    }
}

extension Notification.Name {
    // The open workspace moved to another account, so calendar sources and the Google Calendar route may change.
}
