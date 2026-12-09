import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// 録音セッション終了と meeting 合計時間の更新を、同一 transaction 内で一元的に行う。
package enum RecordingSessionCompletionWriter {
    package struct Request {
        package let recordingSessionId: UUID
        package let meetingId: UUID
        package let endedAt: Date
        package let duration: TimeInterval
        package let updatedAt: Date
        package let meetingStatus: MeetingStatus?
        package var interrupted = false

        package init(
            recordingSessionId: UUID,
            meetingId: UUID,
            endedAt: Date,
            duration: TimeInterval,
            updatedAt: Date,
            meetingStatus: MeetingStatus? = nil,
            interrupted: Bool = false
        ) {
            self.recordingSessionId = recordingSessionId
            self.meetingId = meetingId
            self.endedAt = endedAt
            self.duration = duration
            self.updatedAt = updatedAt
            self.meetingStatus = meetingStatus
            self.interrupted = interrupted
        }
    }

    package enum CompletionError: LocalizedError {
        case recordingSessionMissing

        package var errorDescription: String? {
            L10n.recordingSessionNotActive
        }
    }

    package static func finish(_ request: Request, in db: Database) throws -> RecordingSessionRecord {
        try db.execute(
            sql: """
            UPDATE recording_sessions
            SET endedAt = ?, duration = ?, updatedAt = ?
            WHERE id = ?
            """,
            arguments: [
                request.endedAt,
                request.duration,
                request.updatedAt,
                request.recordingSessionId,
            ]
        )

        let totalDuration = try Double.fetchOne(
            db,
            sql: "SELECT COALESCE(SUM(duration), 0) FROM recording_sessions WHERE meetingId = ?",
            arguments: [request.meetingId]
        ) ?? request.duration
        if var meeting = try MeetingRecord.fetchOne(db, key: request.meetingId) {
            if let meetingStatus = request.meetingStatus {
                meeting.status = meetingStatus
            }
            meeting.duration = totalDuration
            meeting.updatedAt = request.updatedAt
            try meeting.update(db)
        }

        guard let session = try RecordingSessionRecord.fetchOne(db, key: request.recordingSessionId) else {
            throw CompletionError.recordingSessionMissing
        }
        try TranscriptRecord.finishLive(
            meetingId: request.meetingId,
            sessionId: request.recordingSessionId,
            at: request.interrupted ? nil : .now,
            in: db
        )
        return session
    }
}
