import DahliaDomain
import DahliaFoundation
import Foundation

/// Making, changing, and deleting the user's agents. Every view reaches them only through these.
package extension AgentOrchestrator {
    internal static let agentNameLimit = 80

    nonisolated static func agentName(_ name: String) throws -> String {
        guard let name = name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank, name.count <= agentNameLimit else {
            throw AgentInboxService.Failure(message: L10n.agentNameInvalid)
        }
        return name
    }

    /// `soul` becomes the agent's first `SOUL.md`; `workerDeniedTools` are the `AgentWorkerTools` patterns its workers go without.
    func createAgent(
        name: String,
        avatar: String,
        color: String,
        soul: String,
        language: String? = nil,
        workerDeniedTools: [String] = [],
        sources: [AgentSourcePreset] = [],
        timers: [AgentTimerPreset] = [],
        views: AgentViews = .init(),
        workspaceScope: AgentSettings.WorkspaceScope = .all,
        package: AgentPackage? = nil,
        connectorBindings: [String: String] = [:],
        packageOrigin: String = "bundled",
        activate: Bool = true,
        now: Date = .now
    ) async throws -> AgentRecord {
        try package?.validate()
        let name = try Self.agentName(name)
        guard runtime.isValidAgentAvatar(avatar: avatar, color: color) else { throw PiRuntimeError.invalidProtocolResponse }
        let agentsURL = agentLocator.agentsURL
        try PiAgentDirectoryLocator.createPrivateDirectory(agentsURL)
        // Inventory never substitutes for an exclusive claim, and a failed listing is not an empty directory.
        var folders = try FileManager.default.contentsOfDirectory(atPath: agentsURL.path)
        if FileManager.default.fileExists(atPath: agentLocator.legacyAgentsURL.path) {
            folders += try FileManager.default.contentsOfDirectory(atPath: agentLocator.legacyAgentsURL.path)
        }
        let taken = try await agentStore().directories().union(folders)
        var settings = AgentSettings(language: language?.nilIfBlank, workerDeniedTools: package?.definition.tools.workers.denied ?? workerDeniedTools)
        settings.workspaceScope = workspaceScope
        settings.packageViewFiles = package?.files.keys.filter { $0.hasPrefix("views/") }.sorted() ?? []
        settings.definition = package?.definition
        settings.packageOrigin = package == nil ? nil : packageOrigin
        settings.connectorBindings = connectorBindings
        let packageSources = try package.map { try configuredSources($0.definition, bindings: connectorBindings, enabled: activate) }
        let selectedSources = packageSources ?? sources
        if let package, let packageSources {
            let entries = package.definition.automation.sources.filter { $0.kind != "mcp" || connectorBindings[$0.connector ?? ""] != nil }
            for (entry, preset) in zip(entries, packageSources) {
                if case let .configured(source) = preset { settings.packageSourceIDs[entry.id] = source.id }
            }
        }
        let selectedTimers = package?.definition.automation.schedules.map { entry in
            var timer = AgentTimerPreset(name: entry.name.localized, schedule: entry.schedule, note: entry.prompt.localized)
            timer.enabled = activate
            return timer
        } ?? timers
        var agent = AgentRecord(
            id: UUID.v7().uuidString, name: name, directory: AgentHome.directoryName(for: name, taken: taken),
            avatar: avatar, color: color, settings: settings, createdAt: now, updatedAt: now
        )
        let home = agentsURL.appending(path: agent.directory, directoryHint: .isDirectory)
        // Preparation owns its failure cleanup. No SQLite writer is held during filesystem work.
        try await initializeAgentHome(home, agent, package?.soul ?? soul)
        do {
            agent.settings.homeIdentity = try AgentHome.directoryIdentity(home)
            if let package {
                try package.install(in: home)
            } else {
                try views.install(in: URL(fileURLWithPath: CanonicalPath.realPath(home), isDirectory: true))
            }
            let created = try await agentStore().insert(agent, sources: selectedSources, timers: selectedTimers)
            if let chat { Task { await chat.scheduleRuns(accountID: AppAccount.key) } }
            return created
        } catch {
            try? FileManager.default.removeItem(at: home)
            throw error
        }
    }

    /// A Pi process already running keeps the name it started with; the next one gets the new name.
    func updateAgent(_ id: String, name: String, avatar: String, color: String, now: Date = .now) async throws {
        let name = try Self.agentName(name)
        guard runtime.isValidAgentAvatar(avatar: avatar, color: color) else { throw PiRuntimeError.invalidProtocolResponse }
        let agent = try await agentStore().update(id, name: name, avatar: avatar, color: color, now: now)
        _ = try botHome(agent)
        await chat?.publishStates()
    }

    /// Empty follows the default: Pi's model for intake, the conversation's for unattended turns.
    func setAgentModel(
        _ id: String, use: AgentSettings.ModelUse, model: String, effort: String, expected: AgentSettings.ModelChoice? = nil
    ) throws {
        try updateAgentSettings(id) { settings in
            if let expected, settings.modelChoice(for: use) != expected { throw AgentSettingsConflict() }
            settings.setModelChoice(.init(model: model, effort: effort), for: use)
        }
    }

    /// Applies to the agent's own thread from its next turn.
    func setAgentLanguage(_ id: String, _ language: String?) throws {
        try updateAgentSettings(id) { $0.language = language?.nilIfBlank }
    }

    /// Takes effect the next time the agent's Pi starts.
    func setAgentSmartRouting(_ id: String, _ enabled: Bool) throws {
        try updateAgentSettings(id) { $0.smartRouting = enabled }
    }

    /// Applies to new Task runs and caps each tool call of a running Task.
    func setAgentWorkerApprovalMethod(_ id: String, _ method: ChatApprovalMethod) throws {
        try updateAgentSettings(id) { $0.workerApprovalMethod = method }
    }

    /// Takes effect the next time one of its workers' Pi starts; a running worker keeps the tools it started with.
    func setAgentWorkerDeniedTools(_ id: String, _ denied: [String]) throws {
        try updateAgentSettings(id) { $0.workerDeniedTools = denied }
    }

    /// Read and replace settings in one transaction so independent settings edits preserve one another. AI chat's
    /// `settings_set` checks the value it read in the same transaction (`SettingsToolService`).
    func changeAgentSettings(_ id: String, _ update: @Sendable (inout AgentSettings) throws -> Void) throws {
        try updateAgentSettings(id, update)
    }

    private func updateAgentSettings(_ id: String, _ update: (inout AgentSettings) throws -> Void) throws {
        try agentStore().updateSettings(id, update)
        _ = try? botHome(agent(id))
    }

    /// Deletes the agent with its sources, events, Tasks, and Items, optionally moving its home to the Trash. Its conversation
    /// stays in the history, read-only; the threads it launched stay as ordinary chats and keep running.
    func deleteAgent(_ id: String, trashHome: Bool = false) async throws {
        let agent = try agent(id)
        guard deletingAgents.insert(id).inserted else { throw CancellationError() }
        defer { deletingAgents.remove(id) }
        let store = try agentStore()
        try store.validateDeletion(agent, deletingHome: trashHome)
        var moved: (home: URL, trash: URL)?
        if trashHome {
            _ = try AgentHome.deletionURL(agent: agent, locator: agentLocator)
            await chat?.setAgentHomeDeleting(id, deleting: true)
            if let intake = activeIntake, intake.source.agentID == id { await expireIntake(intake.threadID) }
        }
        do {
            try store.validateDeletion(agent, deletingHome: trashHome)
            if trashHome, let home = try AgentHome.deletionURL(agent: agent, locator: agentLocator) {
                moved = try (home, trashAgentHome(home))
            }
            try await store.delete(id, agent: agent, deletingHome: trashHome)
        } catch {
            var failure = error
            if let moved {
                do {
                    try FileManager.default.moveItem(at: moved.trash, to: moved.home)
                } catch {
                    failure = AgentInboxService.Failure(message: "\(L10n.agentHomeRestoreFailed)\n\(moved.trash.path)")
                }
            }
            if trashHome { await chat?.setAgentHomeDeleting(id, deleting: false) }
            throw failure
        }
        if trashHome { await chat?.setAgentHomeDeleting(id, deleting: false) }
        noticeCooldown.remove(id)
        if let threadID = agent.threadID {
            await chat?.retireBotThread(threadID)
        }
        // Closes an intake reading one of its sources, which are gone.
        await drainAlwaysOn()
        await chat?.publishStates()
    }
}
