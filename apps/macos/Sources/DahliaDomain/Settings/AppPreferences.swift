import DahliaFoundation
import Foundation

/// Typed app preferences backed by PreferencesStore; UI observes only the properties it reads.
@MainActor
package final class AppPreferences {
    package nonisolated static let automaticScreenshotIntervalOptions = [
        5,
        10,
        20,
        30,
    ]
    package nonisolated static let automaticScreenshotChangeThresholdPercentOptions = [
        5,
        10,
        20,
        30,
        50,
    ]
    package nonisolated static let automaticScreenshotIntervalSecondsUserDefaultsKey = "automaticScreenshotIntervalSeconds"
    package nonisolated static let automaticScreenshotAdaptiveIntervalKey = "automaticScreenshotAdaptiveIntervalEnabled"
    package nonisolated static let automaticScreenshotChangeThresholdPercentUserDefaultsKey = "automaticScreenshotChangeThresholdPercent"
    package nonisolated static let automaticScreenshotSharedRegionDetectionKey =
        "automaticScreenshotDetectChangesInSharedRegionOnly"
    package nonisolated static let automaticScreenshotSharedRegionCropKey =
        "automaticScreenshotCropToSharedRegion"
    package nonisolated static let automaticScreenshotMeetingWindowSelectionKey =
        "automaticScreenshotSelectsMeetingWindow"
    package nonisolated static let generateSummaryAfterBatchTranscriptionUserDefaultsKey = "generateSummaryAfterBatchTranscription"
    package nonisolated static let exportBatchSummaryToWorkspaceUserDefaultsKey = "exportBatchSummaryToWorkspace"
    package nonisolated static let transcriptionLanguageScopeUserDefaultsKey = "transcriptionLanguageScope"
    package nonisolated static let appLanguageScopeUserDefaultsKey = "appLanguageScope"
    package nonisolated static let enabledLanguageIdentifiersUserDefaultsKey = "enabledLanguageIdentifiers"
    package nonisolated static let transcriptionLocaleUserDefaultsKey = "transcriptionLocale"
    package nonisolated static let automaticTranscriptionLanguageDetectionUserDefaultsKey =
        "automaticTranscriptionLanguageDetectionEnabled"
    package nonisolated static let liveSubtitleLocaleUserDefaultsKey = "liveSubtitleLocale"
    package nonisolated static let liveSubtitleTranslationEnabledKey = "transcriptTranslationEnabled"
    package nonisolated static let liveSubtitleTranslationTargetLanguageKey = "transcriptTranslationTargetLanguage"
    package nonisolated static let batchTranscriptionStallTimeoutUserDefaultsKey = "batchTranscriptionStallTimeoutMinutes"
    package nonisolated static let batchAudioRetentionPeriodUserDefaultsKey = "batchAudioRetentionPeriodDays"
    package nonisolated static let legacyRetainAudioAfterBatchTranscriptionUserDefaultsKey =
        "retainAudioAfterBatchTranscription"
    package nonisolated static let automaticMeetingEndRecordingStopUserDefaultsKey = "automaticMeetingEndRecordingStopEnabled"
    package nonisolated static let meetingSearchRankingWeightsUserDefaultsKey = "meetingSearchRankingWeights"
    package nonisolated static let meetingSearchJudgmentsUserDefaultsKey = "meetingSearchBenchmarkJudgmentsV2"
    package nonisolated static let meetingSidebarRowStyleUserDefaultsKey = "meetingSidebarRowStyle"
    package nonisolated static let defaultMeetingLinkOpenTargetUserDefaultsKey = "defaultMeetingLinkOpenTarget"
    package nonisolated static let googleMeetMeetingLinkOpenTargetUserDefaultsKey = "googleMeetMeetingLinkOpenTarget"
    package nonisolated static let zoomMeetingLinkOpenTargetUserDefaultsKey = "zoomMeetingLinkOpenTarget"
    package nonisolated static let teamsMeetingLinkOpenTargetUserDefaultsKey = "teamsMeetingLinkOpenTarget"
    package nonisolated static let slackMeetingLinkOpenTargetUserDefaultsKey = "slackMeetingLinkOpenTarget"
    package nonisolated static let defaultAutomaticScreenshotIntervalSeconds = 20
    package nonisolated static let defaultAutomaticScreenshotChangeThresholdPercent = 5

    package nonisolated static let chatDeliveryModeUserDefaultsKey = "chatDeliveryMode"
    /// On by default, as in T3 Code.
    package nonisolated static let chatContinueAfterRestartUserDefaultsKey = "chatContinueAfterRestart"

    package nonisolated static func continuesChatsAfterRestart(_ defaults: PreferencesAccess) -> Bool {
        defaults.optionalValue(for: PreferenceKey<Any>(chatContinueAfterRestartUserDefaultsKey)) as? Bool ?? true
    }

    package var chatDeliveryMode: ChatDeliveryMode {
        get { preferences.value(for: PreferenceKeys.chatDeliveryMode, default: .queue) }
        set { preferences.set(newValue, for: PreferenceKeys.chatDeliveryMode) }
    }

    package let preferences: PreferencesStore
    package let appearancePreferences: PreferencesStore
    package let updateLocalization: @MainActor (AppLanguage) -> Void

    package init(
        appearanceDefaults: UserDefaults? = nil,
        generalDefaults: UserDefaults? = nil,
        preferences: PreferencesStore? = nil,
        updateLocalization: @escaping @MainActor (AppLanguage) -> Void = { _ in }
    ) {
        self.updateLocalization = updateLocalization
        let generalDefaults = preferences?.defaults ?? PreferencesStore.resolveDefaults(generalDefaults)
        let appearanceDefaults = appearanceDefaults ?? generalDefaults
        let access = preferences?.access ?? PreferencesAccess(defaults: generalDefaults)
        Self.migrateCalendarEventFilterSettings(in: access)
        Self.migrateLiveSubtitleLocaleSetting(in: access)
        Self.migrateAppLanguageSettings(in: access)
        Self.migrateBatchAudioRetentionPeriodSetting(in: access)
        Self.removeRetiredSettings(in: access)
        self.preferences = preferences ?? PreferencesStore(defaults: generalDefaults)
        appearancePreferences = appearanceDefaults === generalDefaults ? self.preferences : PreferencesStore(defaults: appearanceDefaults)
        meetingNotificationPresentationRawValue = meetingNotificationPresentation.rawValue
        batchTranscriptionStallTimeoutRawValue = batchTranscriptionStallTimeout.rawValue
        updateLocalization(appLanguage)
    }

    package nonisolated static func migrateBatchAudioRetentionPeriodSetting(in defaults: PreferencesAccess) {
        guard defaults.optionalValue(for: PreferenceKey<Any>(batchAudioRetentionPeriodUserDefaultsKey)) == nil,
              defaults.optionalValue(for: PreferenceKey<Any>(legacyRetainAudioAfterBatchTranscriptionUserDefaultsKey)) as? Bool == true
        else { return }
        defaults.set(BatchAudioRetentionPeriod.forever.rawValue, for: PreferenceKey(batchAudioRetentionPeriodUserDefaultsKey))
    }

    /// Settings of the retired Google Drive export and Google OAuth client override.
    package nonisolated static let retiredSettingKeys = [
        "googleOAuthClientIDOverride",
        "exportBatchSummaryToGoogleDocs",
        "googleDriveExportFolderName",
        "googleDriveExportFolderID",
        "googleDriveExportFolderAccountID",
        "googleDriveExportFoldersByAccountScope",
    ]

    package nonisolated static func removeRetiredSettings(in defaults: PreferencesAccess) {
        for key in retiredSettingKeys {
            defaults.remove(for: PreferenceKey<Any>(key))
        }
    }

    // MARK: - Summary Prompt 定数

    /// ベースプロンプト（`# Output Format` より前の共通部分）。
    package nonisolated static let summaryPromptPreamble = """
    # Role and Objective
    <task>
    You are a meeting analyst. Extract a structured summary from the provided <transcript>.
    </task>

    <output_policy>
    - Output only the requested JSON object.
    - Build the summary as sections and typed content blocks.
    - Inline text fields may use Markdown for emphasis and links.
    - Keep the summary easy to scan.
      - Prefer headings and bullet points over long paragraphs.
      - Keep concrete action items out of summary sections; return them only in the top-level `action_items` array.
      - Do not invent facts.
    - Preserve uncertainty where the transcript is ambiguous.
    - Write in a casual yet professional tone.
    </output_policy>

    <citation_policy>
    - Support important claims with transcript references when possible.
    - Add transcript references to each relevant `content.transcript_ref` or `items[].transcript_ref`
      for key decisions, risks, dates, and open questions.
    - Do not over-cite to the point that readability suffers.
    </citation_policy>

    <rendering_rules>
    <transcript_links>
    - Do not put transcript links inside text fields.
    - When referencing the transcript for paragraph/quote/heading/code/image caption text, set that block's `content.transcript_ref`.
    - When referencing the transcript for a list or checklist item, set that item's `transcript_ref`.
    - Each transcript reference must be a single `HH:MM:SS` string, or null when there is no reference.
    - Use the most relevant timestamp for the referenced point.
    </transcript_links>
    <screenshot_embeds>
    - When referencing a screenshot, create an `image` block.
    - Set the image block's `image_id` to the exact provided `<image_id>` UUID.
    - Put any explanation in the image block's `text` caption.
    - Use the screenshot whose timestamp is closest to the referenced point.
    </screenshot_embeds>
    <tables>
    - Do not output tables. Express tabular information as concise lists.
    </tables>
    </rendering_rules>
    """

    /// Auto モード時のデフォルト Output Format セクション。
    package nonisolated static let defaultOutputFormat = """
    # Output Format

    <summary_template>
    - Treat each major heading as one section.
    - Do not add an Action Items section; return action items only in the top-level `action_items` array.
    - Add any other sections you think are necessary.
    </summary_template>
    """

    /// 完全なデフォルトプロンプト（preamble + defaultOutputFormat）。
    package nonisolated static let defaultSummaryPrompt = summaryPromptPreamble + "\n\n" + defaultOutputFormat

    /// customer_meeting プリセットの Output Format セクション。
    package nonisolated static let customerMeetingOutputFormat = """
    # Output Format
    Structure your response using the sections defined in <format>. Treat each heading as one section.

    <format>
    ### 次のステップ
    会話の内容に基づいて、次のステップが何かを整理してください。もし日付が出ていれば、それも含めて記載すること。

    ### 要点・決定事項
    議論の要点や決定事項を整理してください。

    ### 進捗
    進行中の案件やプロジェクトについて整理してください。前回のミーティングからの進捗や、タスクや期限の変更があれば記載します。

    ### 課題・懸念点
    ミーティング中に挙がった課題や懸念点をまとめてください。特に、フォローアップが必要な内容を重点的にリストアップします。
    </format>
    """

}
