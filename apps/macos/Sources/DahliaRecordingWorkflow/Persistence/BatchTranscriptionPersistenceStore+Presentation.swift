import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension BatchTranscriptionPersistenceStore {
    func confirmationPreferences(
        sessionId: UUID,
        suggestedLocaleIdentifier: String,
        confirmationSessionIds: [UUID]?,
        context: BatchTranscriptionPreferencesContext
    ) throws -> BatchTranscriptionConfirmationPreferences {
        try database.read { db in
            try BatchTranscriptionPreferencesAccess.read(
                sessionId: sessionId, suggestedLocaleIdentifier: suggestedLocaleIdentifier,
                confirmationSessionIds: confirmationSessionIds, context: context, in: db
            )

        }
    }

    func pendingRetranscriptionIDs(meetingId: UUID) async throws -> [UUID] {
        try await database.read { db in
            try RecordingSessionRecord
                .filter(Column("meetingId") == meetingId)
                .filter(Column("batchCompletedAt") != nil)
                .filter(sql: "batchLastAttemptAt > batchCompletedAt")
                .order(Column("startedAt").asc)
                .fetchAll(db)
                .map(\.id)

        }
    }

    func confirmationSnapshot(
        sessionId: UUID,
        meetingId: UUID
    ) async throws -> (session: RecordingSessionRecord?, pendingRetranscriptionIds: [UUID], workspaceURL: URL?) {
        try await database.read { db in
            let session = try RecordingSessionRecord.fetchOne(db, key: sessionId)
            let pendingRetranscriptionIds = try RecordingSessionRecord
                .filter(Column("meetingId") == meetingId)
                .order(Column("startedAt").asc)
                .fetchAll(db)
                .filter(\.isBatchRetranscriptionPending)
                .map(\.id)
            let workspaceURL = try MeetingRecord.fetchOne(db, key: meetingId)
                .flatMap { try WorkspaceRecord.fetchOne(db, key: $0.workspaceId) }?
                .url
            return (session, pendingRetranscriptionIds, workspaceURL)

        }
    }

    func confirmationProcessing(sessionId: UUID) async throws -> (processing: RecordingProcessing?, isRetranscriptionPending: Bool) {
        try await database.read { db in
            let session = try RecordingSessionRecord.fetchOne(db, key: sessionId)
            return try (
                processing: RecordingProcessing.load(sessionID: sessionId, in: db),
                isRetranscriptionPending: session?.isBatchRetranscriptionPending == true
            )

        }
    }
}
