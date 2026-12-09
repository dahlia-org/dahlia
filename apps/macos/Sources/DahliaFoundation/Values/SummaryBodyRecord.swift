import Foundation

package struct SummaryBodyRecord: Codable, Sendable {
    package var meetingId: UUID
    package var document: String

    package init(
        meetingId: UUID,
        document: String
    ) {
        self.meetingId = meetingId
        self.document = document
    }
}
