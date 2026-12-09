import DahliaFoundation
import Foundation

/// Typed feature settings retain their released serializers, including migration and retirement rules.
package extension PreferencesAccess {
    var agentMCPSettings: AgentMCPSettings {
        get { withDefaults { AgentMCPSettings.load(defaults: $0) } }
        set { withDefaults { newValue.save(defaults: $0) } }
    }

    func allowMCPProviderAccount(_ id: String) {
        withDefaults { AgentMCPSettings.allowProviderAccount(id, defaults: $0) }
    }

    var piLaunchSettings: PiLaunchSettings {
        get { withDefaults { PiLaunchSettings.load(defaults: $0) } }
        set { withDefaults { newValue.save(defaults: $0) } }
    }

    var localAccountAISettings: LocalAccountAISettings {
        get { withDefaults { LocalAccountAISettings(defaults: $0) } }
        set { withDefaults { newValue.save(to: $0) } }
    }

    var hasMigratedLocalAccountAISettings: Bool {
        value(for: PreferenceKey<Bool>(LocalAccountAISettings.migrationKey), default: false)
    }

    var hasSavedLocalInferenceSettings: Bool {
        value(for: PreferenceKey<Data?>(AccountInferenceSettings.key(connectionID: nil)), default: nil) != nil
    }

    func inferenceSettings(for workspace: WorkspaceRecord) -> AccountInferenceSettings {
        withDefaults { AccountInferenceSettings(workspace: workspace, defaults: $0) }
    }

    func saveLocalInferenceSettings(_ settings: AccountInferenceSettings) {
        withDefaults { settings.save(connectionID: nil, defaults: $0) }
    }
}
