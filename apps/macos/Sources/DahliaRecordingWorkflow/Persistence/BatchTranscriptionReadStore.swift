import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Read-only batch eligibility and retry state derived from persisted recording facts.
package enum BatchTranscriptionReadStore {
    package static func state(meetingId: UUID, dbQueue: any WriteDatabase) throws -> (BatchTranscriptionState?, [UUID]) {
        try dbQueue.read { db in
            let sessions = try RecordingSessionRecord
                .filter(Column("meetingId") == meetingId)
                .order(Column("startedAt").asc)
                .fetchAll(db)
            let state = sessions
                .reversed()
                .compactMap { BatchTranscriptionState.derive(from: $0) }
                .first(where: \.blocksSummaryGeneration)
            let eligibleSessionIds = try Self.fetchEligibleBatchAudioSessionIds(meetingId: meetingId, db: db)
            return (
                state,
                Self.retryableBatchSessionIds(
                    state: state,
                    sessions: sessions,
                    eligibleSessionIds: eligibleSessionIds
                )
            )
        }
    }

    package nonisolated static func fetchEligibleBatchAudioSessionIds(
        meetingId: UUID,
        dbQueue: any WriteDatabase
    ) throws -> [UUID] {
        try dbQueue.read { db in
            try fetchEligibleBatchAudioSessionIds(meetingId: meetingId, db: db)
        }
    }

    package nonisolated static func fetchRetryableBatchSessionIds(
        meetingId: UUID,
        state: BatchTranscriptionState?,
        dbQueue: (any WriteDatabase)?
    ) async throws -> [UUID] {
        guard let dbQueue else { return [] }
        return try await dbQueue.read { db in
            let eligibleSessionIds = try fetchEligibleBatchAudioSessionIds(meetingId: meetingId, db: db)
            let sessions = try RecordingSessionRecord
                .filter(Column("meetingId") == meetingId)
                .order(Column("startedAt").asc)
                .fetchAll(db)
            return retryableBatchSessionIds(
                state: state,
                sessions: sessions,
                eligibleSessionIds: eligibleSessionIds
            )
        }
    }

    package nonisolated static func retryableBatchSessionIds(
        state: BatchTranscriptionState?,
        sessions: [RecordingSessionRecord],
        eligibleSessionIds: [UUID]
    ) -> [UUID] {
        let eligibleSessionIdSet = Set(eligibleSessionIds)
        switch state {
        case let .failed(sessionId, _):
            return eligibleSessionIdSet.contains(sessionId) ? [sessionId] : []
        case let .interrupted(sessionId, false):
            return eligibleSessionIdSet.contains(sessionId) ? [sessionId] : []
        case .interrupted(_, true):
            let pendingSessionIds = sessions.filter(\.isBatchRetranscriptionPending).map(\.id)
            guard !pendingSessionIds.isEmpty,
                  pendingSessionIds.allSatisfy(eligibleSessionIdSet.contains) else { return [] }
            return pendingSessionIds
        case .retranscriptionFailed:
            let pendingSessionIds = sessions.filter(\.isBatchRetranscriptionPending).map(\.id)
            guard !pendingSessionIds.isEmpty,
                  pendingSessionIds.allSatisfy(eligibleSessionIdSet.contains) else { return [] }
            return pendingSessionIds
        default:
            return eligibleSessionIds
        }
    }

    package nonisolated static func fetchEligibleBatchAudioSessionIds(
        meetingId: UUID,
        db: Database
    ) throws -> [UUID] {
        let local = try UUID.fetchAll(
            db,
            sql: """
                SELECT DISTINCT sessions.id
                FROM recording_sessions AS sessions
                JOIN recording_audio_segments AS segments
                  ON segments.recordingSessionId = sessions.id
                JOIN recording_audio_segment_ranges AS ranges
                  ON ranges.audioSegmentId = segments.id
                WHERE sessions.meetingId = ?
                  AND sessions.transcriptionMode = ?
                  AND sessions.batchDiscardedAt IS NULL
                  AND (
                      (
                          sessions.batchCompletedAt IS NOT NULL
                          AND (sessions.batchLastAttemptAt IS NULL OR sessions.batchLastAttemptAt <= sessions.batchCompletedAt)
                      )
                      OR sessions.batchLastError IS NOT NULL
                  )
                  AND segments.state = ?
                  AND segments.purgedAt IS NULL
                  AND NOT EXISTS (
                      SELECT 1 FROM recording_audio_segments AS candidate
                      WHERE candidate.recordingSessionId = sessions.id
                        AND (
                            candidate.state != ?
                            OR candidate.purgedAt IS NOT NULL
                            OR NOT EXISTS (
                                SELECT 1 FROM recording_audio_segment_ranges AS candidateRanges
                                WHERE candidateRanges.audioSegmentId = candidate.id
                            )
                        )
                  )
                ORDER BY sessions.startedAt
            """,
            arguments: [
                meetingId,
                TranscriptionMode.batch.rawValue,
                RecordingAudioSegmentState.ready.rawValue,
                RecordingAudioSegmentState.ready.rawValue,
            ]
        )
        // A recording kept on this Mac as an archive can be transcribed again too.
        let archived = try UUID.fetchAll(db, sql: """
        SELECT a.sessionId FROM recording_archives a
        JOIN recording_sessions s ON s.id = a.sessionId
        WHERE a.meetingId = ? AND a.state = 'saved' AND a.preparedJSON <> '{}'
          AND s.batchDiscardedAt IS NULL
        ORDER BY s.startedAt
        """, arguments: [meetingId])
        return local + archived.filter { !local.contains($0) }
    }
}
