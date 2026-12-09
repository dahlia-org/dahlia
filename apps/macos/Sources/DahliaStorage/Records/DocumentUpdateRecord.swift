import DahliaFoundation
import Foundation
import GRDB

package struct DocumentUpdateRecord: Codable, Sendable {
    package var id: Int64?
    package var documentId: UUID
    package var payload: String
    package var pending: Bool
    package var createdAt: Date

    package init(
        id: Int64? = nil,
        documentId: UUID,
        payload: String,
        pending: Bool,
        createdAt: Date
    ) {
        self.id = id
        self.documentId = documentId
        self.payload = payload
        self.pending = pending
        self.createdAt = createdAt
    }
}

extension DocumentUpdateRecord: FetchableRecord, MutablePersistableRecord {
    package static let databaseTableName = "document_updates"
    package mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}
