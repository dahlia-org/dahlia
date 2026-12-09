import DahliaFoundation
import Foundation
import GRDB

extension RecordingAudioReconciliationIssueRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "recording_audio_reconciliation_issues"
}
