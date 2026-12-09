import Foundation

package struct AgentMemoryRecord: Codable, Identifiable, Sendable, Equatable {
    package var id: UUID
    package var accountID: String
    package var target: String
    package var content: String
    package var createdBy: String
    package var createdAt: Date
    package var updatedAt: Date
    package var position = 0
    /// The agent whose own notes these are; nil for the memory every chat shares.
    package var agentID: String?

    package init(
        id: UUID,
        accountID: String,
        target: String,
        content: String,
        createdBy: String,
        createdAt: Date,
        updatedAt: Date,
        position: Int = 0,
        agentID: String? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.target = target
        self.content = content
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.position = position
        self.agentID = agentID
    }
}
