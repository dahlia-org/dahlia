import Foundation

package enum AgentLearningSettings {
    package static func memoryKey(_ account: String) -> String { "agentMemoryEnabled.\(account)" }
    /// The single review switch before skill and memory organization were split; it seeds both new switches.
    package static func legacyReviewKey(_ account: String) -> String { "agentAutoLearningEnabled.\(account)" }
    package static func skillReviewKey(_ account: String) -> String { "agentSkillReviewEnabled.\(account)" }
    package static func memoryReviewKey(_ account: String) -> String { "agentMemoryReviewEnabled.\(account)" }
    package static func memoryEnabled(
        _ account: String,
        defaults: PreferencesAccess
    ) -> Bool { defaults.optionalValue(for: PreferenceKey<Any>(memoryKey(account))) as? Bool ?? true }
    package static func legacyReviewEnabled(_ account: String, defaults: PreferencesAccess) -> Bool {
        defaults.optionalValue(for: PreferenceKey<Any>(legacyReviewKey(account))) as? Bool ?? true
    }

    package static func skillReviewEnabled(_ account: String, defaults: PreferencesAccess) -> Bool {
        defaults.optionalValue(for: PreferenceKey<Any>(skillReviewKey(account))) as? Bool ?? legacyReviewEnabled(account, defaults: defaults)
    }

    /// Memory reviews also need memory itself.
    package static func memoryReviewEnabled(_ account: String, defaults: PreferencesAccess) -> Bool {
        memoryEnabled(account, defaults: defaults) && defaults
            .optionalValue(for: PreferenceKey<Any>(memoryReviewKey(account))) as? Bool ?? legacyReviewEnabled(
                account,
                defaults: defaults
            )
    }

    package static func reviewEnabled(
        _ account: String,
        defaults: PreferencesAccess
    ) -> Bool { skillReviewEnabled(account, defaults: defaults) || memoryReviewEnabled(
        account,
        defaults: defaults
    ) }

    /// Upstream `memory.nudge_interval` (user turns) and `skills.creation_nudge_interval` (tool-calling responses), default 10.
    package static let reviewIntervalChoices = [5, 10, 20, 50]
    package static func memoryIntervalKey(_ account: String) -> String { "agentMemoryReviewInterval.\(account)" }
    package static func skillIntervalKey(_ account: String) -> String { "agentSkillReviewInterval.\(account)" }
    package static func memoryInterval(
        _ account: String,
        defaults: PreferencesAccess
    ) -> Int { interval(memoryIntervalKey(account), defaults: defaults) }
    package static func skillInterval(_ account: String, defaults: PreferencesAccess) -> Int { interval(skillIntervalKey(account), defaults: defaults)
    }

    package enum ReviewKind: String, CaseIterable, Sendable {
        case memory, skill

        /// The `chat_threads` count of turns or tool iterations since this kind last queued a review.
        package var counterColumn: String { self == .memory ? "memoryTurns" : "skillIterations" }
        /// The `chat_threads` sequence this kind's last completed review read through.
        package var positionColumn: String { self == .memory ? "memoryReviewedSeq" : "skillReviewedSeq" }
    }

    /// Each review has its own account-local model and reasoning level, independent of chat selections.
    package static func reviewModelKey(_ account: String, kind: ReviewKind) -> String { "agentReviewModel.\(kind.rawValue).\(account)" }
    package static func reviewEffortKey(_ account: String, kind: ReviewKind) -> String { "agentReviewEffort.\(kind.rawValue).\(account)" }
    package static func reviewModel(_ account: String, kind: ReviewKind, defaults: PreferencesAccess) -> String {
        defaults.string(for: PreferenceKey(reviewModelKey(account, kind: kind)))
            ?? defaults.string(for: PreferenceKey("agentReviewModel.\(account)")) ?? ""
    }

    package static func reviewEffort(_ account: String, kind: ReviewKind, defaults: PreferencesAccess) -> String {
        (defaults.string(for: PreferenceKey(reviewEffortKey(account, kind: kind)))
            ?? defaults.string(for: PreferenceKey("agentReviewEffort.\(account)")))?.nilIfBlank ?? ReasoningEffortOption.defaultValue
    }

    private static func interval(_ key: String, defaults: PreferencesAccess) -> Int {
        let stored = defaults.integer(for: PreferenceKey(key))
        return stored >= 1 ? stored : 10
    }
}

/// Hermes `curator:` settings and its `auxiliary.curator` model slot. Only `enabled`, `interval_hours`, `archive_after_days`,
/// `consolidate` and the model and effort are user settings; the others keep the upstream defaults.
/// `prune_builtins` does not apply: bundled and package skills are read-only.
package enum SkillCuratorSettings {
    package static let intervalChoices = [24, 72, 168, 336]
    package static let archiveChoices = [14, 30, 60, 90]
    package static let minIdleHours = 2.0
    package static let staleAfterDays = 14
    package static func enabledKey(_ account: String) -> String { "agentSkillCuratorEnabled.\(account)" }
    package static func intervalKey(_ account: String) -> String { "agentSkillCuratorIntervalHours.\(account)" }
    package static func archiveKey(_ account: String) -> String { "agentSkillCuratorArchiveAfterDays.\(account)" }
    package static func consolidateKey(_ account: String) -> String { "agentSkillCuratorConsolidate.\(account)" }
    package static func modelKey(_ account: String) -> String { "agentSkillCuratorModel.\(account)" }
    package static func effortKey(_ account: String) -> String { "agentSkillCuratorEffort.\(account)" }
    /// Pi reference (`provider/id`). Empty is upstream `auto`: Pi's default model for the account.
    package static func model(
        _ account: String,
        defaults: PreferencesAccess
    ) -> String { defaults.string(for: PreferenceKey(modelKey(account))) ?? "" }
    /// Empty is upstream's unset `reasoning_effort`: the default level.
    package static func effort(
        _ account: String,
        defaults: PreferencesAccess
    ) -> String { defaults.string(for: PreferenceKey(effortKey(account))) ?? "" }
    package static func enabled(
        _ account: String,
        defaults: PreferencesAccess
    ) -> Bool { defaults.optionalValue(for: PreferenceKey<Any>(enabledKey(account))) as? Bool ?? true }
    package static func consolidate(
        _ account: String,
        defaults: PreferencesAccess
    ) -> Bool { defaults.bool(for: PreferenceKey(consolidateKey(account))) }
    package static func intervalHours(_ account: String, defaults: PreferencesAccess) -> Int { bounded(
        intervalKey(account),
        default: 168,
        defaults: defaults
    ) }
    package static func archiveAfterDays(_ account: String, defaults: PreferencesAccess) -> Int { bounded(
        archiveKey(account),
        default: 30,
        defaults: defaults
    ) }

    /// Like upstream, a count below 1 falls back to the default instead of archiving everything at once.
    private static func bounded(_ key: String, default value: Int, defaults: PreferencesAccess) -> Int {
        let stored = defaults.integer(for: PreferenceKey(key))
        return stored >= 1 ? stored : value
    }
}
