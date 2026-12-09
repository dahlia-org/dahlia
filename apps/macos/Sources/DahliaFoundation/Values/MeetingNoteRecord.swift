import Foundation

/// 手動ノートを表す 値。meetingId が PK（1 meeting = 1 note）。
package struct MeetingNoteRecord: Codable, Sendable {
    package var meetingId: UUID
    package var text: String
    package var createdAt: Date
    package var updatedAt: Date

    package init(
        meetingId: UUID,
        text: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.meetingId = meetingId
        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
