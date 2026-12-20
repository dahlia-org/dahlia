import DahliaDomain
import DahliaFoundation
import Foundation

package extension AgentOrchestrator {
    /// Tells each agent whose events nobody decided on wait, unless its last notice left some undecided a moment ago.
    func startBotRuns(now: Date) throws {
        var queued = try agentStore().hasQueuedAgentPrompts()
        for agentID in try inboxService().agentsWithUndecidedEvents(now: now) where noticeCooldown.isDue(agentID, now: now) {
            queued = try queueBotNotice(agentID, now: now) || queued
        }
        if queued, let chat { Task { await chat.scheduleRuns(accountID: AppAccount.key) } }
    }

    /// Queues one notice turn in the agent's thread unless one is already queued or running. It waits behind the user's
    /// own turn there, as every queued run of a thread does.
    func queueBotNotice(_ agentID: String, now: Date) throws -> Bool {
        guard !deletingAgents.contains(agentID) else { return false }
        return try agentStore().queueNotice(agentID, now: now)
    }

}
