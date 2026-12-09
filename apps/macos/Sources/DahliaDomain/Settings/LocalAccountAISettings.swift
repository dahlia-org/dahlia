import DahliaFoundation
import Foundation

/// Local account provider credentials. Historical keys remain compatible with released clients.
package struct LocalAccountAISettings: Equatable, Sendable {
    package static let providerKey = "codexAccountProvider"
    package static let databricksProfileKey = "llmDatabricksProfile"
    package static let migrationKey = "localAccountAISettingsMigrated"
    package static let summaryMigrationKey = "localAccountSummarySettingsMigrated"
    package static let summaryModelKey = "codexModelID"
    package static let summaryReasoningEffortKey = "codexReasoningEffort"

    package var provider: AIAccountProvider
    package var databricksProfile: String

    package init(provider: AIAccountProvider, databricksProfile: String) {
        self.provider = provider
        self.databricksProfile = databricksProfile
    }

    package init(defaults: PreferencesAccess) {
        provider = defaults.string(for: PreferenceKey(Self.providerKey))
            .flatMap(AIAccountProvider.init(rawValue:)) ?? .chatGPTSubscription
        databricksProfile = defaults.string(for: PreferenceKey(Self.databricksProfileKey)) ?? ""
    }

    package func save(to defaults: PreferencesAccess) {
        defaults.set(provider.rawValue, for: PreferenceKey(Self.providerKey))
        defaults.set(databricksProfile, for: PreferenceKey(Self.databricksProfileKey))
        defaults.set(true, for: PreferenceKey(Self.migrationKey))
    }
}

/// Device-local preferences shared by the Workspaces belonging to one account.
package struct AccountInferenceSettings: Codable, Equatable, Sendable {
    package var summary = WorkspaceGenerationSettings.Summary()
    package var local = WorkspaceGenerationSettings.LocalProcessing()
    private var savedImageAnalysis: WorkspaceGenerationSettings.ImageAnalysis?
    package var imageAnalysis: WorkspaceGenerationSettings.ImageAnalysis {
        get {
            var settings = savedImageAnalysis ?? .init()
            if settings.model == nil, settings.reasoningEffort == nil {
                settings.model = savedScreenshotSelection?.model
                settings.reasoningEffort = savedScreenshotSelection?.reasoningEffort
            }
            return settings
        }
        set {
            savedImageAnalysis = newValue
            savedScreenshotSelection = nil
        }
    }

    private var savedScreenshotSelection: WorkspaceGenerationSettings.ScreenshotSelection?

    package var automaticProcessing = true
    package var liveTranscriptDraft = false
    package var chatModelID = ""
    package var chatReasoningEffort = ReasoningEffortOption.defaultValue

    /// One key per account: a Dahlia account, or the app's account (`local`).
    package static func key(connectionID: UUID?) -> String {
        "accountInferenceSettings." + (connectionID?.uuidString.lowercased() ?? "local")
    }

    package init(workspace: WorkspaceRecord, defaults: PreferencesAccess) {
        let key = Self.key(connectionID: nil)
        if let data = defaults.optionalValue(for: PreferenceKey<Data>(key)), let saved = try? JSONDecoder().decode(Self.self, from: data) {
            self = saved
            return
        }
        imageAnalysis = workspace.generationSettings.imageAnalysis
        summary = workspace.generationSettings.summary
        local = workspace.generationSettings.local
        automaticProcessing = workspace.generationSettings.automaticProcessing
        liveTranscriptDraft = workspace.generationSettings.liveTranscriptDraft
        chatModelID = workspace.chatModelID
        chatReasoningEffort = workspace.chatReasoningEffort
        // Releases before per-account settings kept the Local Account's summary model in app defaults.
        local.model = defaults.string(for: PreferenceKey(LocalAccountAISettings.summaryModelKey)) ?? local.model
        local.reasoningEffort = defaults.string(for: PreferenceKey(LocalAccountAISettings.summaryReasoningEffortKey)) ?? local.reasoningEffort
    }

    package init(snapshot: WorkspaceAISettingsSnapshot) {
        imageAnalysis = snapshot.generationSettings.imageAnalysis
        summary = snapshot.generationSettings.summary
        local = snapshot.generationSettings.local
        automaticProcessing = snapshot.generationSettings.automaticProcessing
        liveTranscriptDraft = snapshot.generationSettings.liveTranscriptDraft
        chatModelID = snapshot.chatModelID
        chatReasoningEffort = snapshot.chatReasoningEffort
    }

    package func save(connectionID: UUID?, defaults: PreferencesAccess) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, for: PreferenceKey(Self.key(connectionID: connectionID)))
    }

    package func generationSettings(outputLanguage: SummaryLanguage) -> WorkspaceGenerationSettings {
        .init(
            summary: summary,
            outputLanguage: outputLanguage,
            local: local,
            imageAnalysis: imageAnalysis,
            automaticProcessing: automaticProcessing,
            liveTranscriptDraft: liveTranscriptDraft
        )
    }
}
