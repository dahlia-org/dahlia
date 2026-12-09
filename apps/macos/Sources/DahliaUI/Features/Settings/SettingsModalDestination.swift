import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation

/// Window navigation retains the destination and its inputs; the host constructs the view.
@MainActor
package enum SettingsModalDestination {
    case memory(model: AgentLearningSettingsModel, target: String, content: String, onSave: (String) -> Void)
    case skillDetail(ChatSlashCommand)
    case skillEditor(name: String, onSaved: () -> Void)
    case catalogSchema(connection: DatabricksConnection, oauth: DatabricksOAuthService, repository: ProviderAccountSettingsStore?)
    case providerRegistration(
        model: AgentMCPSettingsModel,
        subscriptions: [PiSubscriptionController],
        google: GoogleProviderAccountController,
        capability: AgentProviderCapability? = nil
    )
    case mcpDirect(model: AgentMCPSettingsModel, server: AgentMCPServer?)
    case mcpRegistration(model: AgentMCPSettingsModel, provider: AgentMCPProvider, onConflict: (String, AgentMCPServer) -> Void)
    case mcpReplacement(message: String, suggestedAlias: String?, onReplace: () throws -> Void, onAlias: (String) throws -> Void)
    case mcpServiceReplacement(
        service: String,
        existing: AgentMCPServer,
        model: AgentMCPSettingsModel,
        enable: (String?, AgentMCPServer?) throws -> Void
    )
    case packageInstall(PiPackageSettingsModel)
    case webAccess(PiPackageService)
    case autoReview
    case piRegistry
    case backup(model: BackupSettingsViewModel, storage: BackupStorageModel, recording: RecordingStore, showUnprocessed: (UUID) -> Void)
    case workerTools(model: DahliaBotPanelModel, agentID: String?, onClose: () -> Void, onDisappear: () -> Void)
}

@MainActor
package struct SettingsModalPresentation: Identifiable {
    package let id = UUID.v7()
    package let destination: SettingsModalDestination
}
