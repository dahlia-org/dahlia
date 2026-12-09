import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// SQLite transactions for recording audio; filesystem leases and verification stay in the workflow.
package struct RecordingAudioMetadataStore: Sendable {
    let database: any WriteDatabase
    package init(database: any WriteDatabase) { self.database = database }

    package struct TranscriptionReadPlan: Sendable {
        package let records: [RecordingAudioSegmentRecord]
        package let cutoff: TimeInterval?

        package init(records: [RecordingAudioSegmentRecord], cutoff: TimeInterval? = nil) {
            self.records = records
            self.cutoff = cutoff
        }
    }

    static func advanceDurabilityCursor(
        sessionId: UUID,
        source: RecordingAudioSource,
        at now: Date,
        in db: Database
    ) throws {
        guard var progress = try RecordingAudioSourceProgressRecord.fetchOne(
            db,
            key: ["recordingSessionId": sessionId, "source": source]
        ) else { return }
        let segments = try RecordingAudioSegmentRecord
            .filter(Column("recordingSessionId") == sessionId)
            .filter(Column("source") == source.rawValue)
            .order(Column("segmentIndex").asc)
            .fetchAll(db)
        var expectedIndex = 0
        var cursor: TimeInterval = 0
        for segment in segments {
            guard segment.segmentIndex == expectedIndex,
                  segment.state == .ready,
                  let endOffset = segment.sessionEndOffsetSeconds else { break }
            if expectedIndex > 0, segment.sessionStartOffsetSeconds > cursor + 0.001 {
                break
            }
            cursor = max(cursor, endOffset)
            expectedIndex += 1
        }
        progress.durableThroughOffsetSeconds = cursor
        progress.lastContiguousReadySegmentIndex = expectedIndex == 0 ? nil : expectedIndex - 1
        progress.updatedAt = now
        try progress.update(db)
    }

    static func hasContiguousSegmentIndices(_ records: [RecordingAudioSegmentRecord]) -> Bool {
        let recordsBySource = Dictionary(grouping: records, by: \.source)
        return recordsBySource.values.allSatisfy { sourceRecords in
            sourceRecords.enumerated().allSatisfy { offset, record in
                record.segmentIndex == offset
            }
        }
    }

}
