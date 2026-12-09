import Foundation

package struct MeetingTagRecord: Codable, Equatable, Sendable {
    package var meetingId: UUID
    package var tagId: Int64

    package init(
        meetingId: UUID,
        tagId: Int64
    ) {
        self.meetingId = meetingId
        self.tagId = tagId
    }
}
