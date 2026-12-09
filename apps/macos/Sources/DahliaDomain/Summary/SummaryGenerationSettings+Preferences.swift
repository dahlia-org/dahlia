import DahliaFoundation
import Foundation

package extension SummaryGenerationSettings {
    static func loadDefaults(from defaults: PreferencesAccess) -> Self {
        let preferences = WorkspaceGenerationSettings()
        return Self(
            modelID: preferences.local.model,
            reasoningEffort: preferences.local.reasoningEffort,
            detailLevelInstruction: preferences.summary.detailLevel.instruction,
            languageDisplayName: preferences.outputLanguage.displayName,
            workspacePreferences: preferences,
            customInstructions: AgentChatInstructions.loadForSummary(defaults: defaults)
        )
    }

    /// Resolves persisted job settings without requiring an open window or a presentation model.
    static func captured(workspace: WorkspaceRecord, defaults: PreferencesAccess) -> Self {
        let preferences = AccountInferenceSettings(workspace: workspace, defaults: defaults)
            .generationSettings(outputLanguage: workspace.generationSettings.outputLanguage)
        return Self(
            modelID: preferences.local.model,
            reasoningEffort: preferences.local.reasoningEffort,
            detailLevelInstruction: preferences.summary.detailLevel.instruction,
            languageDisplayName: preferences.outputLanguage.displayName,
            workspaceID: workspace.id,
            workspacePreferences: preferences,
            customInstructions: AgentChatInstructions.loadForSummary(defaults: defaults)
        )
    }

    func applying(workspace: WorkspaceRecord? = nil, options: SummaryGenerationOptions) -> Self {
        let preferences = options.applying(
            to: workspacePreferences ?? workspace?.generationSettings ?? WorkspaceGenerationSettings(),
            usesServer: false
        )
        return Self(
            modelID: preferences.local.model, reasoningEffort: preferences.local.reasoningEffort,
            detailLevelInstruction: preferences.summary.detailLevel.instruction,
            languageDisplayName: preferences.outputLanguage.displayName,
            workspaceID: workspace?.id ?? workspaceID, workspacePreferences: preferences, customInstructions: customInstructions
        )
    }
}
