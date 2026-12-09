import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

/// The user's agents as the window shows them: the sidebar's rows, the card that makes or changes one, and the one
/// waiting for the user to confirm its deletion. The database and the homes are reached off MainActor through
/// `ChatSessionEngine`.
@MainActor
@Observable
package final class AgentsModel {
    package struct Draft: Equatable {
        /// nil while making a new agent.
        package var id: String?
        package var name = ""
        package var avatar = AgentAvatar.random()
        package var color = AgentAvatar.defaultColor
        /// The first `SOUL.md`; only a new agent takes it here, later it is edited in the side panel.
        package var soul = ""
        /// The `AgentWorkerTools` patterns its workers go without; only a new agent takes them here, later the side panel.
        package var workerDeniedTools: [String] = []
    }

    /// The template gallery shown in place of the New agent card. Closing it returns to the card when it was opened from
    /// there, or else closes both.
    package enum TemplateGallery: Equatable { case fromEditor, alone }

    package private(set) var summaries: [AgentOrchestrator.AgentSummary] = []
    /// Each agent's open Item count, kept current by `observeOpenItems` rather than the rows' periodic reload.
    package private(set) var openItems: [String: Int] = [:]
    package private(set) var hasLoaded = false
    package var draft: Draft?
    package var templateGallery: TemplateGallery?
    package var pendingDeletion: AgentRecord?
    package var error: String?
    package private(set) var isBusy = false
    @ObservationIgnored private var identityModels: [String: AgentIdentityModel] = [:]
    private let service: ChatSessionEngine

    package init(service: ChatSessionEngine) {
        self.service = service
    }

    package func refresh() async {
        guard let loaded = try? await service.orchestrator.agentSummaries() else { return }
        summaries = loaded
        let agentIDs = Set(loaded.map(\.id))
        identityModels = identityModels.filter { agentIDs.contains($0.key) }
        hasLoaded = true
    }

    /// Keeps the projection current until its window task is cancelled.
    package func observeOpenItems(in inbox: AgentInboxService) async {
        do {
            for try await counts in inbox.openItemCountChanges() {
                guard !Task.isCancelled else { return }
                if openItems != counts { openItems = counts }
            }
        } catch {}
    }

    /// Identity results outlive the Settings row, including saves completed after leaving the tab.
    package func identity(for agent: AgentRecord) -> AgentIdentityModel {
        if let model = identityModels[agent.id] { return model }
        let model = AgentIdentityModel(agent: agent) { [weak self, service] name, avatar, color in
            let result = await Self.update(agent, service: service, name: name, avatar: avatar, color: color)
            await self?.refresh()
            return result
        }
        identityModels[agent.id] = model
        return model
    }

    /// The agent whose current thread this is, if any.
    package func agent(currentThread threadID: String?) -> AgentRecord? {
        guard let threadID else { return nil }
        return summaries.first { $0.agent.threadID == threadID }?.agent
    }

    package func newAgent() {
        error = nil
        templateGallery = nil
        draft = Draft()
    }

    /// Opens the template gallery over the window, with a blank New agent card behind it.
    package func browseTemplates() {
        newAgent()
        templateGallery = .alone
    }

    /// Fills the card being made with a template, replacing what the user typed, and shows the card.
    package func apply(_ template: AgentTemplate) {
        guard draft?.id == nil else { return }
        draft = Draft(
            name: template.name, avatar: template.avatar, color: template.color, soul: template.soul,
            workerDeniedTools: template.workerDeniedTools
        )
        templateGallery = nil
    }

    package func closeTemplateGallery() {
        if templateGallery == .alone { draft = nil }
        templateGallery = nil
    }

    package func edit(_ agent: AgentRecord) {
        error = nil
        templateGallery = nil
        draft = Draft(id: agent.id, name: agent.name, avatar: agent.avatar, color: agent.color)
    }

    /// Saves the card; returns the new agent so the window can open it.
    package func save() async -> AgentRecord? {
        guard let draft, !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            var created: AgentRecord?
            if let id = draft.id {
                try await service.orchestrator.updateAgent(id, name: draft.name, avatar: draft.avatar, color: draft.color)
                identityModels[id]?.didSaveExternally()
            } else {
                created = try await service.orchestrator.createAgent(
                    name: draft.name, avatar: draft.avatar, color: draft.color, soul: draft.soul,
                    workerDeniedTools: draft.workerDeniedTools
                )
            }
            self.draft = nil
            error = nil
            await refresh()
            return created
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Saves a name or picture changed in place, in the agent's side panel.
    private static func update(
        _ agent: AgentRecord,
        service: ChatSessionEngine,
        name: String,
        avatar: String,
        color: String
    ) async -> (agent: AgentRecord, error: String?) {
        var updateError: String?
        do {
            try await service.orchestrator.updateAgent(agent.id, name: name, avatar: avatar, color: color)
        } catch { updateError = error.localizedDescription }
        let persisted = try? await service.agent(agent.id)
        return (persisted ?? agent, updateError)
    }

    package func delete(_ agent: AgentRecord) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        pendingDeletion = nil
        do {
            try await service.orchestrator.deleteAgent(agent.id)
            error = nil
        } catch { self.error = error.localizedDescription }
        await refresh()
    }
}
