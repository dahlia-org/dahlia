import DahliaRuntimeSupport
import Foundation
import GRDB

/// Making, changing, and deleting the user's agents. Every view reaches them only through these.
extension PiChatService {
    static let agentNameLimit = 80

    nonisolated static func agentName(_ name: String) throws -> String {
        guard let name = name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank, name.count <= agentNameLimit else {
            throw AgentInboxService.Failure(message: L10n.agentNameInvalid)
        }
        return name
    }

    /// `soul` becomes the agent's first `SOUL.md`; `workerDeniedTools` are the `AgentWorkerTools` patterns its workers go without.
    func createAgent(
        name: String, avatar: String, color: String, soul: String, workerDeniedTools: [String] = [], now: Date = .now
    ) async throws -> AgentRecord {
        let name = try Self.agentName(name)
        guard AgentAvatar.isValid(avatar: avatar, color: color) else { throw PiRuntimeError.invalidProtocolResponse }
        let store = try history()
        let agentsURL = agentLocator.agentsURL
        try PiAgentDirectoryLocator.createPrivateDirectory(agentsURL)
        // Inventory never substitutes for an exclusive claim, and a failed listing is not an empty directory.
        let folders = try FileManager.default.contentsOfDirectory(atPath: agentsURL.path)
        let taken = try await store.dbQueue.read { try Set(String.fetchAll($0, sql: "SELECT directory FROM agents")).union(folders) }
        let agent = AgentRecord(
            id: UUID.v7().uuidString, name: name, directory: AgentHome.directoryName(for: name, taken: taken),
            avatar: avatar, color: color, settings: AgentSettings(workerDeniedTools: workerDeniedTools), createdAt: now, updatedAt: now
        )
        let home = agentsURL.appending(path: agent.directory, directoryHint: .isDirectory)
        // Preparation owns its failure cleanup. No SQLite writer is held during filesystem work.
        try await initializeAgentHome(home, agent, soul)
        do {
            try await store.dbQueue.write { try agent.insert($0) }
            return agent
        } catch {
            try? FileManager.default.removeItem(at: home)
            throw error
        }
    }

    /// A Pi process already running keeps the name it started with; the next one gets the new name.
    func updateAgent(_ id: String, name: String, avatar: String, color: String, now: Date = .now) throws {
        let name = try Self.agentName(name)
        guard AgentAvatar.isValid(avatar: avatar, color: color) else { throw PiRuntimeError.invalidProtocolResponse }
        let agent = try history().dbQueue.write { db in
            guard var agent = try AgentRecord.fetchOne(db, key: id) else { throw AgentInboxService.Failure(message: "Agent not found.") }
            agent.name = name
            agent.avatar = avatar
            agent.color = color
            agent.updatedAt = now
            try agent.update(db)
            if let threadID = agent.threadID {
                try db.execute(sql: "UPDATE chat_threads SET title=? WHERE id=?", arguments: [name, threadID])
            }
            return agent
        }
        _ = try botHome(agent)
        publishStates()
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
        try history().dbQueue.write { db in
            guard var agent = try AgentRecord.fetchOne(db, key: id) else { throw AgentInboxService.Failure(message: "Agent not found.") }
            try update(&agent.settings)
            agent.updatedAt = .now
            try agent.update(db, columns: ["settingsJSON", "updatedAt"])
        }
    }

    /// Deletes the agent with its sources (and their intake threads), events, Tasks, and Items, and moves its home to the Trash. Its conversation
    /// stays in the history, read-only; the threads it launched stay as ordinary chats and keep running.
    func deleteAgent(_ id: String) async throws {
        let agent = try agent(id)
        try await history().dbQueue.write { db in
            if let threadID = agent.threadID {
                // Keep requester ancestry for recording and approval rules; only result delivery stops.
                try db.execute(
                    sql: "UPDATE chat_runs SET suppressAutomaticNotification=1 WHERE requestedByThreadID=?",
                    arguments: [threadID]
                )
            }
            try db.execute(sql: "DELETE FROM chat_threads WHERE id IN (SELECT id FROM agent_event_sources WHERE agentID=?)", arguments: [id])
            _ = try AgentRecord.deleteOne(db, key: id)
        }
        botRetryAt[id] = nil
        if let threadID = agent.threadID {
            try history().interruptQueuedRuns(accountID: AppAccount.key, threadID: threadID)
            await retireBotThread(threadID)
        }
        // Closes an intake reading one of its sources, which are gone.
        await drainAlwaysOn()
        let home = agentLocator.agentHomeURL(agent.directory)
        if FileManager.default.fileExists(atPath: home.path) { try FileManager.default.trashItem(at: home, resultingItemURL: nil) }
        publishStates()
    }
}
