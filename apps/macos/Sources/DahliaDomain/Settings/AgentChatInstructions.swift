import DahliaFoundation
import Foundation

/// Custom instruction preferences stay on this Mac, separately for each execution account.
package enum AgentChatInstructions {
    package static func defaultsKey() -> String {
        "chatCustomInstructions.\(AppAccount.key)"
    }

    package static func summaryEnabledKey() -> String {
        "summaryCustomInstructionsEnabled.\(AppAccount.key)"
    }

    package static func loadForSummary(defaults: PreferencesAccess) -> String? {
        guard defaults.bool(for: PreferenceKey(summaryEnabledKey())) else { return nil }
        return load(defaults: defaults).nilIfBlank
    }

    package static func load(defaults: PreferencesAccess) -> String {
        defaults.string(for: PreferenceKey(defaultsKey())) ?? ""
    }
}
