import DahliaFoundation
import SwiftUI

package struct SettingsModalContent: View {
    package let destination: SettingsModalDestination
    package let onClose: () -> Void

    package var body: some View {
        switch destination {
        case let .memory(model, target, content, onSave):
            AgentMemoryEditor(model: model, target: target, content: content, onClose: onClose, onSave: onSave)
        case let .skillDetail(skill):
            AgentSkillDetailView(skill: skill, onClose: onClose)
        case let .skillEditor(name, onSaved):
            AgentSkillEditor(name: name, onClose: onClose, onSaved: onSaved)
        case let .catalogSchema(connection, oauth, repository):
            DatabricksCatalogSchemaSettingsModal(connection: connection, oauth: oauth, repository: repository, onClose: onClose)
        case let .providerRegistration(model, subscriptions, google, capability):
            AgentProviderRegistrationView(model: model, subscriptions: subscriptions, google: google, capability: capability, onClose: onClose)
        case let .mcpDirect(model, server):
            AgentMCPDirectServerView(model: model, server: server, onClose: onClose)
        case let .mcpRegistration(model, provider, onConflict):
            AgentMCPRegistrationView(model: model, provider: provider, onClose: onClose, onConflict: onConflict)
        case let .mcpReplacement(message, alias, replace, addAlias):
            AgentMCPReplaceDialog(message: message, suggestedAlias: alias, onReplace: replace, onAlias: addAlias, onClose: onClose)
        case let .mcpServiceReplacement(service, existing, model, enable):
            AgentMCPReplaceDialog(service: service, existing: existing, model: model, enable: enable, onClose: onClose)
        case let .packageInstall(model):
            AgentPackageInstallView(model: model, onClose: onClose)
        case let .webAccess(service):
            AgentWebAccessSettingsModal(service: service, onClose: onClose)
        case .autoReview:
            AgentPluginSettingsModal(height: 360, onClose: onClose) {
                Form { AgentAutoReviewSettingsSection() }.formStyle(.grouped)
            } actions: {
                Button(L10n.close, action: onClose)
                    .buttonStyle(.dahlia())
                    .keyboardShortcut(.cancelAction)
            }
        case .piRegistry:
            PiRegistryModal(onClose: onClose)
        case let .backup(model, storage, recording, showUnprocessed):
            BackupCreationModal(
                model: model,
                storage: storage,
                captionViewModel: recording,
                onShowUnprocessedRecordings: showUnprocessed,
                onClose: onClose
            )
        case let .workerTools(model, agentID, close, disappear):
            AgentWorkerToolsModal(model: model, agentID: agentID, onClose: close, onDisappear: disappear)
        }
    }

}

private struct AgentWorkerToolsModal: View {
    package let model: DahliaBotPanelModel
    package let agentID: String?
    package let onClose: () -> Void
    package let onDisappear: () -> Void

    package var body: some View {
        ZStack {
            DahliaModalBackdrop(action: onClose)
            AgentWorkerToolsCard(isDisabled: false, onClose: onClose, onDone: onClose) {
                AgentWorkerToolsSettings(model: model, agentID: agentID)
            }
        }
        .onDisappear(perform: onDisappear)
    }

}

/// The save destination stays with the agent whose editor received the input.
package struct AgentWorkerToolsSettings: View {
    package let model: DahliaBotPanelModel
    package let agentID: String?

    package var body: some View {
        AgentWorkerToolsList(
            servers: model.workerToolServers,
            denied: Binding(get: { model.workerDeniedTools }, set: {
                if let agentID { model.setWorkerDeniedTools($0, for: agentID) }
            })
        )
        .id(agentID)
        .disabled(!model.areSettingsLoaded)
    }

}
