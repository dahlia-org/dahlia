import DahliaFoundation
import Foundation

package struct WorkspaceAISettingsSnapshot: Equatable, Sendable {
    package let workspaceID: UUID
    package var localProvider: AIAccountProvider
    package var databricksProfile: String
    package var generationSettings: WorkspaceGenerationSettings
    package var summaryModelID: String { generationSettings.local.model }
    package var summaryReasoningEffort: String { generationSettings.local.reasoningEffort }
    package var chatModelID: String
    package var chatReasoningEffort: String

    package func applyAISettings(to workspace: inout WorkspaceRecord) {
        workspace.generationSettings.outputLanguage = generationSettings.outputLanguage
        workspace.aiSettingsBackfilled = true
    }

    package init(
        workspaceID: UUID,
        localProvider: AIAccountProvider,
        databricksProfile: String,
        generationSettings: WorkspaceGenerationSettings,
        chatModelID: String,
        chatReasoningEffort: String
    ) {
        self.workspaceID = workspaceID
        self.localProvider = localProvider
        self.databricksProfile = databricksProfile
        self.generationSettings = generationSettings
        self.chatModelID = chatModelID
        self.chatReasoningEffort = chatReasoningEffort
    }
}

package extension WorkspaceAISettingsSnapshot {
    init(workspace: WorkspaceRecord, localAccountSettings: LocalAccountAISettings, defaults: UserDefaults) {
        self.init(workspace: workspace, localAccountSettings: localAccountSettings, preferences: PreferencesAccess(defaults: defaults))
    }

    init(workspace: WorkspaceRecord, localAccountSettings: LocalAccountAISettings, preferences: PreferencesAccess) {
        let account = preferences.inferenceSettings(for: workspace)
        workspaceID = workspace.id
        localProvider = localAccountSettings.provider
        databricksProfile = localAccountSettings.databricksProfile
        generationSettings = account.generationSettings(outputLanguage: workspace.generationSettings.outputLanguage)
        chatModelID = account.chatModelID
        chatReasoningEffort = account.chatReasoningEffort
    }
}
