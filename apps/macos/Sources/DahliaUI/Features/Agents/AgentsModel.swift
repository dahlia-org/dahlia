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
        /// Initial instructions for a blank agent. Templates supply their own SOUL.md.
        package var soul = ""
        package var language = ""
        /// The preview and creation use the same source and worker settings.
        fileprivate(set) var template: AgentTemplate?
        var workspaceID: UUID?
        var imported = false
        var connectorBindings: [String: String] = [:]
    }

    struct TemplateGallery {
        let previousDraft: Draft?
    }

    private struct ImportOrigin {
        let draft: Draft?
        let gallery: TemplateGallery?
    }

    private var importOrigin: ImportOrigin?
    package private(set) var summaries: [AgentOrchestrator.AgentSummary] = []
    /// Each agent's open Item count, kept current by `observeOpenItems` rather than the rows' periodic reload.
    package private(set) var openItems: [String: Int] = [:]
    package private(set) var hasLoaded = false
    package var draft: Draft?
    private(set) var templateGallery: TemplateGallery?
    package var pendingDeletion: AgentRecord?
    package var error: String?
    var templates: [AgentTemplate] = []
    var packageConnections: [String: String] = [:]
    package private(set) var isBusy = false
    @ObservationIgnored private var identityModels: [String: AgentIdentityModel] = [:]
    private let service: ChatSessionEngine
    private let readPackage: (URL) async throws -> AgentPackage

    private var existingFolders: [String: UUID?] = [:]
    private let workspaceList: () -> [WorkspaceRecord]
    var workspaces: [WorkspaceRecord] { workspaceList() }

    package init(
        service: ChatSessionEngine,
        workspaces: @escaping () -> [WorkspaceRecord] = { [] },
        readPackage: ((URL) async throws -> AgentPackage)? = nil
    ) {
        workspaceList = workspaces
        self.service = service
        self.readPackage = readPackage ?? { try await service.readAgentPackage($0) }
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
        guard !isBusy else { return }
        importOrigin = nil
        error = nil
        templateGallery = nil
        draft = Draft()
    }

    package func browseTemplates() {
        guard !isBusy, templateGallery == nil else { return }
        templateGallery = TemplateGallery(previousDraft: draft)
        draft = nil
        error = nil
    }

    package func apply(_ template: AgentTemplate) {
        guard !isBusy, templateGallery != nil, draft == nil else { return }
        draft = Draft(
            name: template.name, avatar: template.avatar, color: template.color,
            language: templateGallery?.previousDraft?.language ?? "", template: template,
            workspaceID: template.requiresWorkspace && workspaces.count == 1 ? workspaces.first?.id : nil
        )
    }

    func loadTemplates() async {
        guard templates.isEmpty else { return }
        do {
            templates = try await service.bundledAgentPackages().map { AgentTemplate(package: $0) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func importPackage(_ url: URL) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let package = try await readPackage(url)
            let template = AgentTemplate(package: package)
            if draft?.imported != true { importOrigin = ImportOrigin(draft: draft, gallery: templateGallery) }
            draft = Draft(
                name: template.name,
                avatar: template.avatar,
                color: template.color,
                template: template,
                workspaceID: template.requiresWorkspace && workspaces.count == 1 ? workspaces.first?.id : nil,
                imported: true
            )
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func loadWorkspaceFolders() async {
        let connectors = await service.orchestrator.loadBotConnectors().settings
        packageConnections = Dictionary(uniqueKeysWithValues: connectors.servers.compactMap { server in
            connectors.connectionID(for: server.name).map { ($0, server.name) }
        })
        let folders = await service.workspaceFolders()
        guard !Task.isCancelled else { return }
        existingFolders = folders
    }

    func workspaceLabel(_ workspace: WorkspaceRecord) -> String {
        guard workspaces.contains(where: { $0.id != workspace.id && $0.name == workspace.name }) else { return workspace.name }
        return "\(workspace.name) (\(TypeID.encode(workspace.id, as: .workspace).suffix(8)))"
    }

    func workspaceScope(for draft: Draft) -> AgentSettings.WorkspaceScope? {
        if draft.workspaceID == nil, draft.template?.requiresWorkspace != true { return .all }
        guard let workspace = workspaces.first(where: { $0.id == draft.workspaceID }) else { return nil }
        let scopes = summaries.compactMap(\.agent.settings.workspaceScope)
        let folder = scopes.first { $0.workspaceID == workspace.id }?.workspaceFolder
            ?? existingFolders.compactMap { $0.value == workspace.id ? $0.key : nil }.min()
            ?? AgentDirectoryName.workspace(
                for: workspace.name,
                taken: Set(scopes.map(\.workspaceFolder) + [AgentSettings.WorkspaceScope.all.workspaceFolder]).union(existingFolders.keys)
            )
        return .init(workspaceID: workspace.id, workspaceFolder: folder, analyzesAccounts: false)
    }

    /// Close just the front card. The gallery keeps the draft it was opened from.
    func cancelEditor() {
        guard !isBusy else { return }
        error = nil
        if draft?.imported == true {
            draft = importOrigin?.draft
            templateGallery = importOrigin?.gallery
            importOrigin = nil
        } else if draft != nil {
            draft = nil
        } else {
            draft = templateGallery?.previousDraft
            templateGallery = nil
        }
    }

    package func edit(_ agent: AgentRecord) {
        guard !isBusy else { return }
        importOrigin = nil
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
                guard let scope = workspaceScope(for: draft) else {
                    error = L10n.agentAnalysisInvalid
                    return nil
                }
                created = try await service.orchestrator.createAgent(
                    name: draft.name, avatar: draft.avatar, color: draft.color, soul: draft.template?.soul ?? draft.soul,
                    language: draft.language, workerDeniedTools: draft.template?.workerDeniedTools ?? [],
                    sources: draft.template?.sources ?? [], timers: draft.template?.timers ?? [],
                    workspaceScope: scope, package: draft.template?.package,
                    connectorBindings: draft.connectorBindings, packageOrigin: draft.imported ? "imported" : "bundled", activate: !draft.imported
                )
            }
            self.draft = nil
            importOrigin = nil
            templateGallery = nil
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
