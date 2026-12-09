import DahliaFoundation
import Foundation
import GRDB

package struct AgentReviewRecord: Codable, Identifiable, Sendable {
    package var id: String
    package var accountID: String
    package var threadID: String
    package var kind: String
    package var snapshot: String
    package var model: String?
    package var effort: String
    package var status: String
    package var notified = false
    package var createdAt: Date
    /// The last chat item seq its snapshot holds; a completed review moves its kind's position here. Nil before v70.
    package var throughSeq: Int64?

    package init(
        id: String,
        accountID: String,
        threadID: String,
        kind: String,
        snapshot: String,
        model: String? = nil,
        effort: String,
        status: String,
        notified: Bool = false,
        createdAt: Date,
        throughSeq: Int64? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.threadID = threadID
        self.kind = kind
        self.snapshot = snapshot
        self.model = model
        self.effort = effort
        self.status = status
        self.notified = notified
        self.createdAt = createdAt
        self.throughSeq = throughSeq
    }
}

extension AgentReviewRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_reviews"
}
