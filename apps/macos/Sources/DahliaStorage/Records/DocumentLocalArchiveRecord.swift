import DahliaFoundation
import Foundation
import GRDB

package struct DocumentLocalArchiveRecord: Codable, Sendable {
    package let id: UUID
    package let workspaceId: UUID
    package let meetingId: UUID?
    package let name: String
    package let payload: String
    package let createdAt: Date
    package enum CodingKeys: String, CodingKey { case id, workspaceId = "workspace_id", meetingId, name, payload, createdAt }

    package init(
        id: UUID,
        workspaceId: UUID,
        meetingId: UUID? = nil,
        name: String,
        payload: String,
        createdAt: Date
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.meetingId = meetingId
        self.name = name
        self.payload = payload
        self.createdAt = createdAt
    }
}

extension DocumentLocalArchiveRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "document_local_archives"
}
