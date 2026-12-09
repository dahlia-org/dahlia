import DahliaFoundation
import Foundation
import GRDB

package struct DocumentPrivateCopyRecord: Codable, Sendable {
    package var id: UUID
    package var workspaceId: UUID
    package var meetingId: UUID?
    package var kind = "notes"
    package var title = ""
    package var checkpoint: String
    package var text: String
    package var createdAt: Date
    package var updatedAt: Date
    enum CodingKeys: String, CodingKey { case id, workspaceId = "workspace_id", meetingId, kind, title, checkpoint, text, createdAt, updatedAt }

    package init(
        id: UUID,
        workspaceId: UUID,
        meetingId: UUID? = nil,
        kind: String = "notes",
        title: String = "",
        checkpoint: String,
        text: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.meetingId = meetingId
        self.kind = kind
        self.title = title
        self.checkpoint = checkpoint
        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension DocumentPrivateCopyRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "document_private_copies"
}
