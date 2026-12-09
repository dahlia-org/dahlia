import Foundation

/// Immutable LLM settings captured when a summary job starts.
package struct SummaryGenerationSettings: Codable, Equatable, Sendable {
    package let modelID: String?
    package let reasoningEffort: String
    package let detailLevelInstruction: String
    package let languageDisplayName: String
    package var workspaceID: UUID?
    package var workspacePreferences: WorkspaceGenerationSettings?
    package var customInstructions: String?

    package func applying(detailLevel: SummaryDetailLevel?) -> Self {
        guard let detailLevel else { return self }
        return Self(
            modelID: modelID, reasoningEffort: reasoningEffort,
            detailLevelInstruction: detailLevel.instruction, languageDisplayName: languageDisplayName,
            workspaceID: workspaceID, workspacePreferences: workspacePreferences, customInstructions: customInstructions
        )
    }

    package init(
        modelID: String? = nil,
        reasoningEffort: String,
        detailLevelInstruction: String,
        languageDisplayName: String,
        workspaceID: UUID? = nil,
        workspacePreferences: WorkspaceGenerationSettings? = nil,
        customInstructions: String? = nil
    ) {
        self.modelID = modelID
        self.reasoningEffort = reasoningEffort
        self.detailLevelInstruction = detailLevelInstruction
        self.languageDisplayName = languageDisplayName
        self.workspaceID = workspaceID
        self.workspacePreferences = workspacePreferences
        self.customInstructions = customInstructions
    }
}
