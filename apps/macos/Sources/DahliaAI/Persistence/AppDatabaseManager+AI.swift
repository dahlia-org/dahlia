import DahliaDomain

package extension AppDatabaseManager {
    var agentInbox: AgentInboxService { AgentInboxService(dbQueue: dataStore) }
    var chatThreads: ChatThreadStore { ChatThreadStore(dbQueue: dataStore) }
}
