import DahliaFoundation
import Foundation

package extension AppPreferences {

    // MARK: - アカウント別のミーティング設定

    /// Meeting settings that released builds kept per account under `meetingSettings.<account>`; the single-account
    /// migration restores the source account's values into these keys.
    nonisolated static let accountMeetingSettingKeys = [
        transcriptionLocaleUserDefaultsKey,
        automaticTranscriptionLanguageDetectionUserDefaultsKey,
        exportBatchSummaryToWorkspaceUserDefaultsKey,
        automaticMeetingEndRecordingStopUserDefaultsKey,
        "liveSubtitleOverlayEnabled",
        liveSubtitleLocaleUserDefaultsKey,
        "liveSubtitleSourceMode",
        "liveSubtitleOverlaySegmentCount",
        liveSubtitleTranslationEnabledKey,
        liveSubtitleTranslationTargetLanguageKey,
        automaticScreenshotAdaptiveIntervalKey,
        automaticScreenshotIntervalSecondsUserDefaultsKey,
        automaticScreenshotChangeThresholdPercentUserDefaultsKey,
        automaticScreenshotSharedRegionDetectionKey,
        automaticScreenshotSharedRegionCropKey,
        automaticScreenshotMeetingWindowSelectionKey,
        defaultMeetingLinkOpenTargetUserDefaultsKey,
        googleMeetMeetingLinkOpenTargetUserDefaultsKey,
        zoomMeetingLinkOpenTargetUserDefaultsKey,
        teamsMeetingLinkOpenTargetUserDefaultsKey,
        slackMeetingLinkOpenTargetUserDefaultsKey,
    ]
    nonisolated static let meetingSettingsAccountUserDefaultsKey = "meetingSettingsAccount"

    nonisolated static func meetingSettingsUserDefaultsKey(for accountKey: String) -> String {
        "meetingSettings.\(accountKey)"
    }

    nonisolated static func migrateLiveSubtitleLocaleSetting(in userDefaults: PreferencesAccess) {
        guard userDefaults.optionalValue(for: PreferenceKey<Any>(liveSubtitleLocaleUserDefaultsKey)) == nil else { return }
        let localeIdentifier = userDefaults.string(for: PreferenceKey(transcriptionLocaleUserDefaultsKey)) ?? Locale.current.identifier
        userDefaults.set(localeIdentifier, for: PreferenceKey(liveSubtitleLocaleUserDefaultsKey))
    }

    nonisolated static func normalizedOption(_ value: Int, options: [Int], defaultValue: Int) -> Int {
        guard !options.isEmpty else { return defaultValue }
        if options.contains(value) {
            return value
        }
        return options.first(where: { value <= $0 }) ?? options[options.count - 1]
    }

}
