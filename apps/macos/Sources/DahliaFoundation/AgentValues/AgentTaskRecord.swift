import Foundation

/// A Task: a thread Super Agent launched, with whether it is still in progress. The thread does the work; only the user
/// or Super Agent ends a Task, so a thread that stopped is not a finished one.
package struct AgentTaskRecord: Codable, Identifiable, Sendable {
    package var id: String
    package var agentID: String
    package var title: String
    /// The message the thread was launched with.
    package var instructions: String
    package var threadID: String?
    package var status: String
    package var createdAt: Date
    package var updatedAt: Date
    /// An explicit finish still waiting for the thread to become idle. New work cancels it.
    package var settleRequestedAt: Date?
    /// Retained after automatic settlement so late input confirmation can supersede only its own finish.
    package var settleRequestID: String?

    package init(
        id: String,
        agentID: String,
        title: String,
        instructions: String,
        threadID: String? = nil,
        status: String,
        createdAt: Date,
        updatedAt: Date,
        settleRequestedAt: Date? = nil,
        settleRequestID: String? = nil
    ) {
        self.id = id
        self.agentID = agentID
        self.title = title
        self.instructions = instructions
        self.threadID = threadID
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.settleRequestedAt = settleRequestedAt
        self.settleRequestID = settleRequestID
    }
}
