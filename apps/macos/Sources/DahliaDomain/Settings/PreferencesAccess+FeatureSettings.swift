import DahliaFoundation
import Foundation

/// Typed feature settings retain their released serializers, including migration and retirement rules.
package extension PreferencesAccess {
    var agentMCPSettings: AgentMCPSettings {
        get { AgentMCPSettings.load(defaults: self) }
        set { newValue.save(defaults: self) }
    }

    func allowMCPProviderAccount(_ id: String) {
        AgentMCPSettings.allowProviderAccount(id, defaults: self)
    }

    var piLaunchSettings: PiLaunchSettings {
        get { PiLaunchSettings.load(defaults: self) }
        set { newValue.save(defaults: self) }
    }

    var localAccountAISettings: LocalAccountAISettings {
        get { LocalAccountAISettings(defaults: self) }
        set { newValue.save(to: self) }
    }

    var hasMigratedLocalAccountAISettings: Bool {
        value(for: PreferenceKey<Bool>(LocalAccountAISettings.migrationKey), default: false)
    }

    var hasSavedLocalInferenceSettings: Bool {
        value(for: PreferenceKey<Data?>(AccountInferenceSettings.key(connectionID: nil)), default: nil) != nil
    }

    func inferenceSettings(for workspace: WorkspaceRecord) -> AccountInferenceSettings {
        AccountInferenceSettings(workspace: workspace, defaults: self)
    }

    func saveLocalInferenceSettings(_ settings: AccountInferenceSettings) {
        settings.save(connectionID: nil, defaults: self)
    }
}
