import DahliaDomain
import DahliaFoundation
import Foundation

package extension SummaryGenerationSettings {
    @MainActor
    static func current(
        _ settings: AppSettings? = nil,
        workspaceAISettings: WorkspaceAISettingsModel? = nil,
        detailLevel: SummaryDetailLevel? = nil,
        workspace: WorkspaceRecord? = nil,
        defaults: UserDefaults? = nil
    ) -> Self {
        let defaults = defaults.map { PreferencesAccess(defaults: $0) } ?? settings?.preferences.access ?? PreferencesAccess()
        let preferences = workspace.map { workspace in
            (workspaceAISettings ?? settings?.workspaceAISettings)?.generationSettings(for: workspace)
                ?? AccountInferenceSettings(workspace: workspace, defaults: defaults)
                .generationSettings(outputLanguage: workspace.generationSettings.outputLanguage)
        }
            ?? WorkspaceGenerationSettings()
        return Self(
            modelID: preferences.local.model,
            reasoningEffort: preferences.local.reasoningEffort,
            detailLevelInstruction: (detailLevel ?? preferences.summary.detailLevel).instruction,
            languageDisplayName: preferences.outputLanguage.displayName,
            workspaceID: workspace?.id,
            workspacePreferences: preferences,
            customInstructions: AgentChatInstructions.loadForSummary(defaults: defaults)
        )
    }

}
