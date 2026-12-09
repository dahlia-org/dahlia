import Foundation

package struct DocumentRecoveryRecord: Codable, Sendable {
    package var id: UUID
    package var documentId: UUID
    package var blocksJSON: String
    package var reason: String
    package var pending: Bool
    package var createdAt: Date
    package var serverSequence: Int64?

    package init(
        id: UUID,
        documentId: UUID,
        blocksJSON: String,
        reason: String,
        pending: Bool,
        createdAt: Date,
        serverSequence: Int64? = nil
    ) {
        self.id = id
        self.documentId = documentId
        self.blocksJSON = blocksJSON
        self.reason = reason
        self.pending = pending
        self.createdAt = createdAt
        self.serverSequence = serverSequence
    }
}
