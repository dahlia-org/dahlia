import Foundation

/// The Canvas an agent drew for one meeting (`canvas/v1` JSON). `dahlia-mcp` writes it; the app renders and deletes it.
package struct MeetingCanvasRecord: Codable, Sendable {
    package var meetingId: UUID
    package var body: String
    package var revision: Int
    package var createdAt: Date
    package var updatedAt: Date

    package init(
        meetingId: UUID,
        body: String,
        revision: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.meetingId = meetingId
        self.body = body
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
