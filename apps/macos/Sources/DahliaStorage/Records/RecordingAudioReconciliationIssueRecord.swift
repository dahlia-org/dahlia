import DahliaFoundation
import Foundation
import GRDB

/// Local-only audit row for files or states that the reconciler deliberately leaves untouched.
package struct RecordingAudioReconciliationIssueRecord: Codable, Equatable, Sendable {
    package var id: UUID
    package var recordingSessionId: UUID?
    package var audioSegmentId: UUID?
    package var relativePath: String?
    package var reason: String
    package var firstObservedAt: Date
    package var lastObservedAt: Date
    package var resolvedAt: Date?

    package init(
        id: UUID,
        recordingSessionId: UUID? = nil,
        audioSegmentId: UUID? = nil,
        relativePath: String? = nil,
        reason: String,
        firstObservedAt: Date,
        lastObservedAt: Date,
        resolvedAt: Date? = nil
    ) {
        self.id = id
        self.recordingSessionId = recordingSessionId
        self.audioSegmentId = audioSegmentId
        self.relativePath = relativePath
        self.reason = reason
        self.firstObservedAt = firstObservedAt
        self.lastObservedAt = lastObservedAt
        self.resolvedAt = resolvedAt
    }
}

extension RecordingAudioReconciliationIssueRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "recording_audio_reconciliation_issues"
}
