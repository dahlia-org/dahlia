import DahliaFoundation
import Foundation
import GRDB

extension TranscriptSegmentRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "transcript_segments"
}
