import DahliaFoundation
import Foundation
import GRDB

extension TranscriptSegmentBodyRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "transcript_segment_bodies"
}
