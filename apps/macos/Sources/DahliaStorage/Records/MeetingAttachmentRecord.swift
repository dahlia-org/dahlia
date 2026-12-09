import DahliaFoundation
import Foundation
import GRDB

package struct MeetingAttachmentRecord: Codable, Sendable {
    package var id: UUID
    package var meetingId: UUID
    package var fileId: UUID
    package var capturedAt: Date?
    package var sessionId: UUID?
    package var createdAt: Date

    package init(
        id: UUID,
        meetingId: UUID,
        fileId: UUID,
        capturedAt: Date? = nil,
        sessionId: UUID? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.meetingId = meetingId
        self.fileId = fileId
        self.capturedAt = capturedAt
        self.sessionId = sessionId
        self.createdAt = createdAt
    }
}

extension MeetingAttachmentRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meeting_attachments"
}
