import Foundation

package struct TranscriptSegmentBodyRecord: Codable, Sendable {
    package var segmentId: UUID
    package var text: String

    package init(
        segmentId: UUID,
        text: String
    ) {
        self.segmentId = segmentId
        self.text = text
    }
}
