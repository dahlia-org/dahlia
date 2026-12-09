import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension BatchTranscriptionPersistenceStore {
    func markAttemptStarted(sessionId: UUID, attemptDate: Date) async throws {
        try await database.write { db in
            try db.execute(
                sql: """
                UPDATE recording_sessions
                SET batchLastAttemptAt = CASE
                        WHEN batchLastAttemptAt IS NULL OR ? > batchLastAttemptAt THEN ?
                        ELSE batchLastAttemptAt
                    END,
                    batchAttemptCount = batchAttemptCount + 1,
                    batchLastError = NULL, batchFailureKind = NULL, updatedAt = ?
                WHERE id = ?
                  AND (batchCompletedAt IS NULL OR batchLastAttemptAt > batchCompletedAt)
                  AND batchDiscardedAt IS NULL
                """,
                arguments: [attemptDate, attemptDate, attemptDate, sessionId]
            )
            guard db.changesCount == 1 else { throw CancellationError() }

        }
    }

    func claimForQueue(sessionId: UUID, now: Date) async throws -> Bool {
        try await database.write { db in
            try db.execute(
                sql: """
                UPDATE recording_sessions
                SET batchLastAttemptAt = COALESCE(batchLastAttemptAt, ?),
                    batchLastError = NULL, batchFailureKind = NULL, updatedAt = ?
                WHERE id = ?
                  AND transcriptionMode = ?
                  AND (batchCompletedAt IS NULL OR batchLastAttemptAt > batchCompletedAt)
                  AND batchDiscardedAt IS NULL
                """,
                arguments: [now, now, sessionId, TranscriptionMode.batch.rawValue]
            )
            return db.changesCount == 1

        }
    }

    func failedSessionIDs(sessionId: UUID) async throws -> [UUID] {
        try await database.read { db in
            guard let session = try RecordingSessionRecord.fetchOne(db, key: sessionId),
                  session.isBatchRetranscriptionPending else { return [sessionId] }
            return try RecordingSessionRecord.filter(Column("meetingId") == session.meetingId)
                .fetchAll(db).filter(\.isBatchRetranscriptionPending).map(\.id)

        }
    }

    func persistFailure(sessionId: UUID, message: String, kind: BatchFailureKind?) async throws -> Bool {
        try await database.write { db in
            try db.execute(
                sql: """
                UPDATE recording_sessions
                SET batchLastError = ?, batchFailureKind = ?, updatedAt = ?
                WHERE id = ?
                  AND batchDiscardedAt IS NULL
                  AND (batchCompletedAt IS NULL OR batchLastAttemptAt > batchCompletedAt)
                """,
                arguments: [message, kind, Date.now, sessionId]
            )
            return db.changesCount == 1

        }
    }

    func failureNotificationContext(sessionId: UUID) throws -> (meetingId: UUID, isRetranscription: Bool) {
        try database.read { db in
            guard let session = try RecordingSessionRecord.fetchOne(db, key: sessionId) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return (session.meetingId, session.isBatchRetranscriptionPending)

        }
    }
}
