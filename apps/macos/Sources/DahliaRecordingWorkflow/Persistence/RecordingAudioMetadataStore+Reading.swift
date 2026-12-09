import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension RecordingAudioMetadataStore {
    func refreshIntegrity(checkpoints: [(UUID, Date)]) async throws {
        try await database.write { db in
            for (segmentId, verifiedAt) in checkpoints {
                try db.execute(
                    sql: """
                    UPDATE recording_audio_segments
                    SET integrityVerifiedAt = ?, updatedAt = ?
                    WHERE id = ? AND state = ?
                    """,
                    arguments: [verifiedAt, verifiedAt, segmentId, RecordingAudioSegmentState.ready.rawValue]
                )
            }

        }
    }

    func ranges(segmentIds: [UUID]) async throws -> [RecordingAudioSegmentRangeRecord] {
        try await database.read { db in
            try RecordingAudioSegmentRangeRecord
                .filter(segmentIds.contains(Column("audioSegmentId")))
                .order(Column("audioSegmentId").asc, Column("startFrame").asc)
                .fetchAll(db)

        }
    }

    func pendingSegmentIDs(sessionId: UUID) async throws -> [UUID] {
        try await database.read { db in
            try UUID.fetchAll(
                db,
                sql: """
                SELECT id FROM recording_audio_segments
                WHERE recordingSessionId = ? AND state IN (?, ?)
                ORDER BY source, segmentIndex
                """,
                arguments: [
                    sessionId,
                    RecordingAudioSegmentState.recording.rawValue,
                    RecordingAudioSegmentState.finalizing.rawValue,
                ]
            )

        }
    }

    func transcriptionReadPlan(sessionId: UUID) async throws -> TranscriptionReadPlan {
        try await database.read { db in
            let records = try RecordingAudioSegmentRecord
                .filter(Column("recordingSessionId") == sessionId)
                .order(Column("source").asc, Column("segmentIndex").asc)
                .fetchAll(db)
            guard !records.isEmpty else { throw RecordingAudioStoreError.missingFile }
            guard records.allSatisfy({ [.ready, .failed].contains($0.state) }) else {
                throw RecordingAudioStoreError.invalidState
            }
            guard records.contains(where: { $0.state == .failed }) else {
                guard Self.hasContiguousSegmentIndices(records) else {
                    throw RecordingAudioStoreError.invalidState
                }
                return TranscriptionReadPlan(records: records, cutoff: nil)
            }

            let progress = try RecordingAudioSourceProgressRecord
                .filter(Column("recordingSessionId") == sessionId)
                .fetchAll(db)
            let requiredProgress = progress.filter(\.isRequired)
            guard !requiredProgress.isEmpty,
                  let durableCutoff = requiredProgress.map(\.durableThroughOffsetSeconds).min(),
                  durableCutoff > 0 else {
                throw RecordingAudioStoreError.invalidState
            }
            let readyPrefixBySource = Dictionary(
                uniqueKeysWithValues: progress.compactMap { item in
                    item.lastContiguousReadySegmentIndex.map { (item.source, $0) }
                }
            )
            let transcribableRecords = records.filter { record in
                guard record.state == .ready,
                      let lastReadyIndex = readyPrefixBySource[record.source],
                      record.segmentIndex <= lastReadyIndex else { return false }
                return record.sessionStartOffsetSeconds < durableCutoff
            }
            guard !transcribableRecords.isEmpty,
                  Self.hasContiguousSegmentIndices(transcribableRecords) else {
                throw RecordingAudioStoreError.invalidState
            }
            return TranscriptionReadPlan(records: transcribableRecords, cutoff: durableCutoff)

        }
    }
}
