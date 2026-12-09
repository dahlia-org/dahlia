import DahliaDomain
import DahliaFoundation
import Foundation

/// Model visibility choices in Dahlia, by Pi reference (`provider/id`), kept in account-local app defaults.
package enum AgentModelSettings {
    package static func isSubscriptionModelOn(_ reference: String, choices: [String: Bool]) -> Bool {
        choices[reference] ?? [
            "anthropic/claude-opus-5-5", "anthropic/claude-sonnet-5-5", "anthropic/claude-haiku-5-5",
            "openai/gpt-6.1-sol", "openai/gpt-6.1-terra", "openai/gpt-6-luna",
        ].contains(reference)
    }

    package static func defaultsKey() -> String {
        "agentGatewayModels.\(AppAccount.key)"
    }

    package static func choices(defaults: PreferencesAccess) -> [String: Bool] {
        defaults.optionalValue(for: PreferenceKey<[String: Any]>(defaultsKey())) as? [String: Bool] ?? [:]
    }

    package static func setModel(_ reference: String, on: Bool, defaults: PreferencesAccess) {
        var choices = choices(defaults: defaults)
        choices[reference] = on
        defaults.set(choices, for: PreferenceKey(defaultsKey()))
    }
}
