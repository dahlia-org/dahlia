import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Durable post-recording decisions. Execution and retry ownership stay in PostRecordingPipeline.
package struct PostRecordingRecoveryStore: Sendable {
    let database: any WriteDatabase
    package init(database: any WriteDatabase) { self.database = database }

    package enum RecoveryAction: Sendable {
        case failure, summary, transcription, confirmation
    }

    package struct Recovery: Sendable {
        package let session: RecordingSessionRecord
        package let processing: RecordingProcessing
        package let action: RecoveryAction
        package let workspaceURL: URL?
        package let meetingName: String
        package let sessionIDs: [UUID]
        package let completedSessionIDs: [UUID]
        package init(
            session: RecordingSessionRecord,
            processing: RecordingProcessing,
            action: RecoveryAction,
            workspaceURL: URL?,
            meetingName: String,
            sessionIDs: [UUID],
            completedSessionIDs: [UUID]
        ) {
            self.session = session
            self.processing = processing
            self.action = action
            self.workspaceURL = workspaceURL
            self.meetingName = meetingName
            self.sessionIDs = sessionIDs
            self.completedSessionIDs = completedSessionIDs
        }
    }

    package func recoverableSessions() async throws -> [RecordingSessionRecord] {
        try await database.read { db in
            try RecordingSessionRecord.filter(sql: "processingJSON IS NOT NULL AND endedAt IS NOT NULL AND batchDiscardedAt IS NULL")
                .order(Column("startedAt").asc).fetchAll(db)

        }
    }

    package func completedSession(sessionID: UUID) async throws -> RecordingSessionRecord {
        try await database.read { db in
            guard let session = try RecordingSessionRecord.fetchOne(db, key: sessionID),
                  session.endedAt != nil, session.batchDiscardedAt == nil else { throw CocoaError(.fileNoSuchFile) }
            return session

        }
    }

    package func summaryContext(meetingID: UUID, sessionIDs: [UUID]) async throws -> (URL?, String, [UUID]) {
        try await database.read { db in
            let meeting = try MeetingRecord.fetchOne(db, key: meetingID)
            let workspace = try meeting.flatMap { try WorkspaceRecord.fetchOne(db, key: $0.workspaceId) }
            let finished = try RecordingSessionRecord.filter(sessionIDs.contains(Column("id"))).fetchAll(db)
                .filter { $0.batchCompletedAt != nil && !$0.isBatchRetranscriptionPending }.map(\.id)
            return (workspace?.url, meeting?.name ?? L10n.newMeeting, finished)

        }
    }

    package func confirmationPreferences(
        sessionID: UUID,
        localeIdentifier: String,
        context: BatchTranscriptionPreferencesContext
    ) async throws -> BatchTranscriptionConfirmationPreferences {
        try await database.read { db in
            try BatchTranscriptionPreferencesAccess.read(
                sessionId: sessionID, suggestedLocaleIdentifier: localeIdentifier,
                context: context, in: db
            )

        }
    }

    package func confirmedRecovery(
        sessionID: UUID,
        processingID: UUID,
        result: BatchTranscriptionConfirmationService.Result
    ) async throws -> Recovery {
        try await database.read { db in
            guard let session = try RecordingSessionRecord.fetchOne(db, key: sessionID),
                  let saved = try RecordingProcessing.load(sessionID: sessionID, in: db),
                  saved.id == processingID, saved.stage == .transcribing,
                  let meeting = try MeetingRecord.fetchOne(db, key: result.meetingId),
                  session.meetingId == meeting.id else { throw CancellationError() }
            return try Recovery(
                session: session, processing: saved, action: .transcription,
                workspaceURL: WorkspaceRecord.fetchOne(db, key: meeting.workspaceId)?.url,
                meetingName: meeting.name.nilIfBlank ?? L10n.newMeeting,
                sessionIDs: result.sessionIds, completedSessionIDs: []
            )

        }
    }

    package func isReady(sessionIDs: [UUID]) async throws -> Bool {
        try await database.read { db in
            let sessions = try RecordingSessionRecord.filter(sessionIDs.contains(Column("id"))).fetchAll(db)
            return sessions.count == Set(sessionIDs).count
                && sessions.allSatisfy { $0.batchCompletedAt != nil && !$0.isBatchRetranscriptionPending }

        }
    }

    package func canContinue(recovery: Recovery) async throws -> Bool {
        try await database.read { db in
            guard let current = try RecordingProcessing.load(sessionID: recovery.session.id, in: db) else { return false }
            return current.id == recovery.processing.id && current.stage != .cancelled && current.stage != .succeeded && current.stage != .failed

        }
    }
}
