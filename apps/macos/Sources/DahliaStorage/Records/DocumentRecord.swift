import DahliaFoundation
import Foundation
import GRDB

package struct DocumentRecord: Codable, Sendable {
    package var id: UUID
    package var workspaceId: UUID
    package var meetingId: UUID?
    package var kind = "notes"
    package var title = ""
    package var schemaVersion = 2
    package var revision = 0
    package var generation: UUID?
    package var checkpoint: String
    package var checkpointSequence: Int64 = 0
    package var projectionSequence: Int64 = 0
    package var recoverySequence: Int64 = 0
    package var recoveryCursor: String?
    package var text = ""
    package var createdAt: Date
    package var updatedAt: Date
    package var lastAccessedAt: Date?
    package var resident = true
    package var locallyEdited = false
    enum CodingKeys: String, CodingKey {
        case id, workspaceId = "workspace_id", meetingId, kind, title, schemaVersion, revision, generation
        case checkpoint, checkpointSequence, projectionSequence, recoverySequence, recoveryCursor, text, createdAt, updatedAt, lastAccessedAt,
             resident, locallyEdited
    }

    package init(
        id: UUID,
        workspaceId: UUID,
        meetingId: UUID? = nil,
        kind: String = "notes",
        title: String = "",
        schemaVersion: Int = 2,
        revision: Int = 0,
        generation: UUID? = nil,
        checkpoint: String,
        checkpointSequence: Int64 = 0,
        projectionSequence: Int64 = 0,
        recoverySequence: Int64 = 0,
        recoveryCursor: String? = nil,
        text: String = "",
        createdAt: Date,
        updatedAt: Date,
        lastAccessedAt: Date? = nil,
        resident: Bool = true,
        locallyEdited: Bool = false
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.meetingId = meetingId
        self.kind = kind
        self.title = title
        self.schemaVersion = schemaVersion
        self.revision = revision
        self.generation = generation
        self.checkpoint = checkpoint
        self.checkpointSequence = checkpointSequence
        self.projectionSequence = projectionSequence
        self.recoverySequence = recoverySequence
        self.recoveryCursor = recoveryCursor
        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastAccessedAt = lastAccessedAt
        self.resident = resident
        self.locallyEdited = locallyEdited
    }
}

extension DocumentRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "documents"
    package static func notes(in db: Database, meetingID: UUID) throws -> Self? {
        try filter(Column("meetingId") == meetingID).filter(Column("kind") == "notes").fetchOne(db)
    }
}
