import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension RecordingAudioMetadataStore {
    private static func isDiscardable(_ session: RecordingSessionRecord) -> Bool {
        guard session.transcriptionMode == .batch,
              session.endedAt != nil,
              session.batchCompletedAt == nil,
              session.batchDiscardedAt == nil else { return false }
        return session.batchLastError?.nilIfBlank != nil
            || (session.batchLastAttemptAt == nil && session.batchAttemptCount == 0)
    }

    func claimUnprocessedDiscard(id: UUID, expectedWorkspaceId: UUID) async throws -> Bool {
        try await database.write { db in
            guard var session = try RecordingSessionRecord.fetchOne(db, key: id),
                  let meeting = try MeetingRecord.fetchOne(db, key: session.meetingId),
                  meeting.workspaceId == expectedWorkspaceId,
                  Self.isDiscardable(session),
                  try RecordingAudioSegmentRecord
                  .filter(Column("recordingSessionId") == id)
                  .fetchCount(db) > 0 else { return false }
            let now = Date.now
            session.batchDiscardedAt = now
            session.batchLastError = nil
            session.batchFailureKind = nil
            session.updatedAt = now
            try session.update(db)
            _ = try TranscriptSegmentRecord
                .filter(Column("sessionId") == id)
                .deleteAll(db)
            return true

        }
    }

    func hasSegmentedAudio(id: UUID) async throws -> Bool {
        try await database.read { db in
            try RecordingAudioSegmentRecord
                .filter(Column("recordingSessionId") == id)
                .fetchCount(db) > 0

        }
    }

    func claimFailedDiscard(id: UUID) async throws -> Bool {
        try await database.write { db in
            guard var session = try RecordingSessionRecord.fetchOne(db, key: id),
                  session.transcriptionMode == .batch,
                  session.batchCompletedAt == nil,
                  session.batchDiscardedAt == nil,
                  session.batchLastError?.nilIfBlank != nil else { return false }
            let now = Date.now
            session.batchDiscardedAt = now
            session.batchLastError = nil
            session.batchFailureKind = nil
            session.updatedAt = now
            try session.update(db)
            _ = try TranscriptSegmentRecord
                .filter(Column("sessionId") == id)
                .deleteAll(db)
            return true

        }
    }
}
