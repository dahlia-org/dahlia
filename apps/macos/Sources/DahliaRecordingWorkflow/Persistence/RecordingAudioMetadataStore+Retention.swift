import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension RecordingAudioMetadataStore {
    func requestPurge(sessionId: UUID, includeFailed: Bool, retentionCutoff: Date?, now: Date) async throws -> Bool {
        try await database.write { db in
            if let retentionCutoff {
                let isEligible = try Bool.fetchOne(
                    db,
                    sql: """
                    SELECT EXISTS (
                        SELECT 1 FROM recording_sessions
                        WHERE id = ?
                          AND transcriptionMode = ?
                          AND batchCompletedAt IS NOT NULL
                          AND batchDiscardedAt IS NULL
                          AND endedAt IS NOT NULL
                          AND endedAt <= ?
                          AND batchCompletedAt <= ?
                          AND (batchLastAttemptAt IS NULL OR batchLastAttemptAt <= batchCompletedAt)
                    )
                    """,
                    arguments: [
                        sessionId,
                        TranscriptionMode.batch.rawValue,
                        retentionCutoff,
                        retentionCutoff,
                    ]
                ) ?? false
                guard isEligible else { return false }
            }
            let records = try RecordingAudioSegmentRecord
                .filter(Column("recordingSessionId") == sessionId)
                .fetchAll(db)
            for var record in records {
                switch record.state {
                case .ready:
                    break
                case .purgePending, .purged:
                    continue
                case .failed where includeFailed:
                    break
                case .recording, .finalizing, .failed:
                    throw RecordingAudioStoreError.invalidState
                }
                record.state = .purgePending
                record.purgeRequestedAt = now
                record.updatedAt = now
                try record.update(db)
            }
            return true

        }
    }

    func archive(sessionId: UUID) async throws -> RecordingArchiveRecord? {
        try await database.read { db in
            try RecordingArchiveRecord.fetchOne(db, key: sessionId)
        }
    }

    func expireArchive(sessionId: UUID) async throws {
        try await database.write { db in
            try db.execute(
                sql: "UPDATE recording_archives SET state = 'expired', preparedJSON = '{}' WHERE sessionId = ?",
                arguments: [sessionId]
            )

        }
    }

    func segmentCount(sessionId: UUID) async throws -> Int {
        try await database.read { db in
            try RecordingAudioSegmentRecord
                .filter(Column("recordingSessionId") == sessionId)
                .fetchCount(db)

        }
    }

    func hasUnpurgedSegments(sessionId: UUID) async throws -> Bool {
        try await database.read { db in
            try RecordingAudioSegmentRecord
                .filter(Column("recordingSessionId") == sessionId)
                .filter(Column("state") != RecordingAudioSegmentState.purged.rawValue)
                .fetchCount(db) > 0

        }
    }
}
