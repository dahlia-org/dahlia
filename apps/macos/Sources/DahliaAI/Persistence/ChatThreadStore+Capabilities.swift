import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatThreadStore {
    var agents: AgentDirectoryStore { AgentDirectoryStore(database: dbQueue) }
    func memory(validateContent: @escaping @Sendable (String) throws -> Void) -> AgentMemoryService {
        AgentMemoryService(database: dbQueue, validateContent: validateContent)
    }

    func skills(presetSkillNames: Set<String>, validateContent: @escaping @Sendable (String) throws -> Void) -> AgentSkillService {
        AgentSkillService(database: dbQueue, presetSkillNames: presetSkillNames, validateContent: validateContent)
    }

    func learning(preferences: PreferencesAccess) -> AgentLearningStore {
        AgentLearningStore(database: dbQueue, preferences: preferences)
    }

    func inbox(_ agentID: String = "") -> AgentInboxService { agents.inbox(agentID) }

    func isBotThread(_ threadID: String) -> Bool { AgentDirectoryStore.isBotThread(threadID, in: dbQueue) }
    func isRetiredBotThread(_ threadID: String) -> Bool { AgentDirectoryStore.isRetiredBotThread(threadID, in: dbQueue) }
    func intakeContext(_ threadID: String) -> ChatIntakeContext? {
        AgentInboxService.intakeContext(threadID: threadID, in: dbQueue)
    }

    func searchThreads(
        accountID: String,
        query: String,
        limit: Int,
        callerAgentID: String?
    ) async throws -> (threads: [ChatThreadSummary], hasMore: Bool) {
        try await SearchQueryService.searchChatPage(
            accountID: accountID, criteria: .init(text: String(query.prefix(1024))), offset: 0,
            limit: min(max(limit, 1), 50), callerAgentID: callerAgentID, topLevelOnly: true, dbQueue: dbQueue
        )
    }
}
