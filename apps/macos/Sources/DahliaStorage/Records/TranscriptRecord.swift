import DahliaFoundation
import Foundation
import GRDB

extension TranscriptRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "transcripts"
}
