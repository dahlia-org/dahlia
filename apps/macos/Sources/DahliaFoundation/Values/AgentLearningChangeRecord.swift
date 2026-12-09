import Foundation

package struct AgentLearningChangeRecord: Codable, Identifiable, Sendable {
    package var id: UUID
    package var accountID: String
    package var kind: String
    package var target: String
    package var before: String?
    package var after: String?
    package var status: String
    package var source: String
    package var threadID: String?
    package var reviewID: String?
    package var createdAt: Date
    /// The agent whose own notes these are; nil for the memory every chat shares.
    package var agentID: String?

    package init(
        id: UUID,
        accountID: String,
        kind: String,
        target: String,
        before: String? = nil,
        after: String? = nil,
        status: String,
        source: String,
        threadID: String? = nil,
        reviewID: String? = nil,
        createdAt: Date,
        agentID: String? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.kind = kind
        self.target = target
        self.before = before
        self.after = after
        self.status = status
        self.source = source
        self.threadID = threadID
        self.reviewID = reviewID
        self.createdAt = createdAt
        self.agentID = agentID
    }
}
