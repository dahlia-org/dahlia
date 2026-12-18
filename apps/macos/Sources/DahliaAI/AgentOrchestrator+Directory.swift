import DahliaDomain
import DahliaFoundation
import Foundation

package extension AgentOrchestrator {
    /// Account-directory cache misses may read SQLite, so build the panel's connector snapshot on this actor.
    func loadBotConnectors() -> (settings: AgentMCPSettings, providers: [AgentMCPProvider]) {
        let settings = mcpSettings()
        let accountProviders = runtime.databricksWorkspaces().map { AgentMCPProvider(workspaceURL: $0) }
        let accountIDs = Set(accountProviders.map(\.id))
        return (settings, accountProviders + settings.providers.filter { !accountIDs.contains($0.id) })
    }

    struct PanelSettings: Sendable {
        package let sources: [AgentSourceRecord]
        package let events: [AgentEventRecord]
        package let timers: [AgentTimerRecord]
        package let paused: Bool
        package let scheduleStatuses: [String: String]
    }

    func loadAlwaysOnSettings(_ agentID: String) throws -> PanelSettings {
        let inbox = try inboxService(agentID)
        let events = try inbox.recentEvents()
        return try PanelSettings(
            sources: inbox.sources(), events: events, timers: inbox.timers(), paused: inbox.isPaused(),
            scheduleStatuses: agentStore().scheduleStatuses(events)
        )
    }

    func updateAlwaysOnSettings(_ agentID: String, change: @Sendable (AgentInboxService) throws -> Void) throws {
        try change(inboxService(agentID))
    }

    func loadBotTasks(_ agentID: String, limit: Int) throws -> (active: [AgentTaskRecord], finished: [AgentTaskRecord]) {
        try inboxService(agentID).tasks(limit: limit)
    }

    /// The user's complete standing guidance, for the side panel to show and edit.
    func loadBotSoul(_ agentID: String) throws -> String {
        try AgentHome.soulFile(botHome(agent(agentID)))
    }

    func saveBotSoul(_ agentID: String, _ text: String) throws {
        try AgentHome.saveSoul(text, home: botHome(agent(agentID)))
    }

    func botSoulURL(_ agentID: String) throws -> URL {
        try botHome(agent(agentID)).appending(path: "SOUL.md")
    }

    /// The Source's intake thread, made the first time the user opens it or an intake runs.
    func intakeThread(sourceID: String) throws -> String {
        try agentStore().intakeThread(sourceID: sourceID)
    }

    /// What the sidebar's row for an agent shows.
    struct AgentSummary: Sendable, Equatable, Identifiable {
        package var agent: AgentRecord
        package var updatedAt: Date?
        package var preview: String?
        package var id: String { agent.id }
    }

    /// Every agent, oldest first, in one read.
    func agentSummaries() throws -> [AgentSummary] {
        try agentStore().summaries().map { row in
            AgentSummary(
                agent: row.agent, updatedAt: row.updatedAt,
                preview: row.preview.map { String(ChatPromptCodec.visibleUserText(from: $0).prefix(200)) }
            )
        }
    }

    func agent(_ id: String) throws -> AgentRecord {
        try agentStore().agent(id)
    }

    func botHome(_ agent: AgentRecord) throws -> URL {
        let home = agentLocator.agentHomeURL(agent.directory)
        try AgentHome.ensure(home, agent: agent, instructions: AgentPrompts.botSystemPrompt(name: agent.name))
        return home
    }

    func botSoul(_ agent: AgentRecord) -> String {
        do { return try AgentHome.soul(botHome(agent)) } catch {
            runtime.reportAgentError(error, source: "agentHome")
            return AgentHome.soul(agentLocator.agentHomeURL(agent.directory))
        }
    }
}
