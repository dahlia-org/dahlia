import Foundation

/// Dahlia calls a persistent conversation a Thread; a provider session is only its resume state.
package struct ChatThreadRecord: Codable, Sendable {
    package var id: String
    package var accountID: String
    package var parentThreadID: String?
    package var title: String
    package var model: String?
    package var reasoningEffort: String?
    package var status = "idle"
    package var createdAt: Date
    package var updatedAt: Date
    package var memoryTurns = 0
    package var skillIterations = 0
    package var lastSeenSeq: Int64 = -1
    /// Set on a thread a scheduled run wrote before agent timers replaced them; it stays as read-only history.
    package var scheduleID: String?
    /// When the user settled it, or its agent Task was finished: done for now, kept out of the active list until a run
    /// starts in it again.
    package var settledAt: Date?
    /// The agent whose thread this is (its conversation, an earlier one, or a task it delegated); nil for other chats.
    package var agentID: String?

    package init(
        id: String,
        accountID: String,
        parentThreadID: String? = nil,
        title: String,
        model: String? = nil,
        reasoningEffort: String? = nil,
        status: String = "idle",
        createdAt: Date,
        updatedAt: Date,
        memoryTurns: Int = 0,
        skillIterations: Int = 0,
        lastSeenSeq: Int64 = -1,
        scheduleID: String? = nil,
        settledAt: Date? = nil,
        agentID: String? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.parentThreadID = parentThreadID
        self.title = title
        self.model = model
        self.reasoningEffort = reasoningEffort
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.memoryTurns = memoryTurns
        self.skillIterations = skillIterations
        self.lastSeenSeq = lastSeenSeq
        self.scheduleID = scheduleID
        self.settledAt = settledAt
        self.agentID = agentID
    }
}
