import DahliaFoundation
import Foundation
import GRDB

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

extension TranscriptSegmentBodyRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "transcript_segment_bodies"
}
