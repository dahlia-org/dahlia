import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension RecordingAudioMetadataStore {
    func sessionIDs() async throws -> [UUID] {
        try await database.read { db in
            try UUID.fetchAll(
                db,
                sql: "SELECT DISTINCT recordingSessionId FROM recording_audio_segments"
            )

        }
    }

    func segmentIDs(sessionId: UUID) async throws -> [UUID] {
        try await database.read { db in
            try UUID.fetchAll(
                db,
                sql: """
                SELECT id FROM recording_audio_segments
                WHERE recordingSessionId = ?
                ORDER BY source, segmentIndex
                """,
                arguments: [sessionId]
            )

        }
    }

    func reconcileSession(sessionId: UUID) async throws {
        try await database.write { db in
            guard var session = try RecordingSessionRecord.fetchOne(db, key: sessionId),
                  session.transcriptionMode == .batch else { return }
            let segments = try RecordingAudioSegmentRecord
                .filter(Column("recordingSessionId") == sessionId)
                .fetchAll(db)
            guard !segments.isEmpty,
                  !segments.contains(where: { [.recording, .finalizing, .purgePending].contains($0.state) }) else {
                return
            }
            let maximumEndOffset = segments.compactMap(\.sessionEndOffsetSeconds).max() ?? 0
            if session.endedAt == nil {
                session = try RecordingSessionCompletionWriter.finish(
                    RecordingSessionCompletionWriter.Request(
                        recordingSessionId: session.id,
                        meetingId: session.meetingId,
                        endedAt: session.startedAt.addingTimeInterval(maximumEndOffset),
                        duration: maximumEndOffset,
                        updatedAt: .now,
                        meetingStatus: nil
                    ),
                    in: db
                )
            }

            let hasFailure = segments.contains(where: { $0.state == .failed })
            let progressRows = try RecordingAudioSourceProgressRecord
                .filter(Column("recordingSessionId") == sessionId)
                .fetchAll(db)
            let durableOffset = progressRows
                .filter(\.isRequired)
                .map(\.durableThroughOffsetSeconds)
                .min() ?? 0
            if hasFailure, session.batchCompletedAt == nil, session.batchDiscardedAt == nil {
                let durableTime = session.startedAt
                    .addingTimeInterval(durableOffset)
                    .formatted(date: .omitted, time: .standard)
                session.batchLastError = L10n.recordingAudioRecoveryIncomplete(durableTime: durableTime)
                session.batchFailureKind = .recordingRecovery
                session.updatedAt = .now
                try session.update(db)
            }
            for var progress in progressRows {
                progress.captureState = hasFailure && progress.failureCode != nil ? .failed : .ended
                progress.updatedAt = .now
                try progress.update(db)
            }

        }
    }
}
