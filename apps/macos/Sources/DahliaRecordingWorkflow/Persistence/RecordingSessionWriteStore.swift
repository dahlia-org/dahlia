import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// 録音開始時の DB I/O を MainActor から分離し、開始に必要な値だけを返す。
package struct RecordingSessionWriteStore: Sendable {
    private let database: any WriteDatabase
    package init(database: any WriteDatabase) { self.database = database }
    package struct NewRequest: Sendable {
        package let meetingId: UUID
        package let recordingSessionId: UUID
        package let workspaceId: UUID
        package let requestedProjectId: UUID?
        package let initialName: String
        package let allowsCalendarSeriesProjectInheritance: Bool
        package let calendarEvent: CalendarEvent?
        package let startedAt: Date
        package let transcriptionMode: TranscriptionMode
        package var liveDraft = false

        package init(
            meetingId: UUID,
            recordingSessionId: UUID,
            workspaceId: UUID,
            requestedProjectId: UUID? = nil,
            initialName: String,
            allowsCalendarSeriesProjectInheritance: Bool,
            calendarEvent: CalendarEvent? = nil,
            startedAt: Date,
            transcriptionMode: TranscriptionMode,
            liveDraft: Bool = false
        ) {
            self.meetingId = meetingId
            self.recordingSessionId = recordingSessionId
            self.workspaceId = workspaceId
            self.requestedProjectId = requestedProjectId
            self.initialName = initialName
            self.allowsCalendarSeriesProjectInheritance = allowsCalendarSeriesProjectInheritance
            self.calendarEvent = calendarEvent
            self.startedAt = startedAt
            self.transcriptionMode = transcriptionMode
            self.liveDraft = liveDraft
        }
    }

    package struct NewResult: Sendable {
        package let projectId: UUID?
        package let projectName: String?
        package let recordingSession: RecordingSessionRecord

        package init(projectId: UUID? = nil, projectName: String? = nil, recordingSession: RecordingSessionRecord) {
            self.projectId = projectId
            self.projectName = projectName
            self.recordingSession = recordingSession
        }
    }

    package struct AppendRequest: Sendable {
        package let meetingId: UUID
        package let recordingSessionId: UUID
        package let recordingStartDate: Date
        package let transcriptionMode: TranscriptionMode
        package var liveDraft = false

        package init(
            meetingId: UUID,
            recordingSessionId: UUID,
            recordingStartDate: Date,
            transcriptionMode: TranscriptionMode,
            liveDraft: Bool = false
        ) {
            self.meetingId = meetingId
            self.recordingSessionId = recordingSessionId
            self.recordingStartDate = recordingStartDate
            self.transcriptionMode = transcriptionMode
            self.liveDraft = liveDraft
        }
    }

    package struct AppendResult: Sendable {
        package let recordingSession: RecordingSessionRecord
        package let existingSegmentIds: Set<UUID>
        package let previousRecordingSessions: [RecordingSessionRecord]
        package let resolvedRecordingStartTime: Date
        package let resetsRecordingStartOnCancel: Bool

        package init(
            recordingSession: RecordingSessionRecord,
            existingSegmentIds: Set<UUID>,
            previousRecordingSessions: [RecordingSessionRecord],
            resolvedRecordingStartTime: Date,
            resetsRecordingStartOnCancel: Bool
        ) {
            self.recordingSession = recordingSession
            self.existingSegmentIds = existingSegmentIds
            self.previousRecordingSessions = previousRecordingSessions
            self.resolvedRecordingStartTime = resolvedRecordingStartTime
            self.resetsRecordingStartOnCancel = resetsRecordingStartOnCancel
        }
    }

    package func createNew(
        _ request: NewRequest
    ) async throws -> NewResult {
        try await database.write { db in
            if let calendarEvent = request.calendarEvent {
                try CalendarEventRecord.upsert(event: calendarEvent, now: request.startedAt, in: db)
            }
            let projectId = try MeetingRecord.resolvedProjectIdForNewMeeting(
                requestedProjectId: request.requestedProjectId,
                calendarEvent: request.calendarEvent,
                workspaceId: request.workspaceId,
                allowsCalendarSeriesProjectInheritance: request.allowsCalendarSeriesProjectInheritance,
                in: db
            )
            let calendarEventKey = request.calendarEvent?.key
            let meeting = MeetingRecord(
                id: request.meetingId,
                workspaceId: request.workspaceId,
                projectId: projectId,
                name: request.initialName.trimmingCharacters(in: .whitespacesAndNewlines),
                status: request.transcriptionMode == .realtime ? .ready : .transcriptNotFound,
                createdAt: request.startedAt,
                updatedAt: request.startedAt,
                recordingStartedAt: request.startedAt,
                calendarEventIcalUid: calendarEventKey?.icalUid,
                calendarEventRecurrenceId: calendarEventKey?.recurrenceId
            )
            try meeting.insert(db)
            let recordingSession = Self.makeRecordingSession(
                id: request.recordingSessionId,
                meetingId: request.meetingId,
                startedAt: request.startedAt,
                offsetSeconds: 0,
                transcriptionMode: request.transcriptionMode
            )
            try recordingSession.insert(db)
            try TranscriptRecord.beginLive(recordingSession, liveDraft: request.liveDraft, in: db)
            let projectName = try projectId.flatMap { id in
                try ProjectRecord.fetchResolved(id: id, in: db)?.path
            }
            return NewResult(
                projectId: projectId,
                projectName: projectName,
                recordingSession: recordingSession
            )
        }
    }

    package func createAppending(
        _ request: AppendRequest
    ) async throws -> AppendResult {
        try await database.write { db in
            let meeting = try MeetingRecord.fetchOne(db, key: request.meetingId)
            let segments = try Row.fetchAll(
                db,
                sql: "SELECT id, startedAt AS startTime, endedAt AS endTime FROM transcript_segments WHERE meetingId = ? ORDER BY startedAt",
                arguments: [request.meetingId]
            )
            let previousSessions = try RecordingSessionRecord
                .filter(Column("meetingId") == request.meetingId)
                .order(Column("offsetSeconds").asc, Column("startedAt").asc)
                .fetchAll(db)
            let existingRecordingStartTime = try Date.fetchOne(
                db,
                sql: """
                SELECT MIN(recording_sessions.startedAt)
                FROM recording_sessions
                WHERE recording_sessions.meetingId = ?
                  AND \(RecordingSessionRecord.hasRecordingEvidenceSQL)
                """,
                arguments: [request.meetingId]
            )
            let firstSegmentStartTime: Date? = segments.first?["startTime"]
            let lastSegmentEndTime: Date? = segments.last.map { $0["endTime"] ?? $0["startTime"] }
            let resolvedRecordingStartTime = meeting?.recordingStartedAt
                ?? existingRecordingStartTime
                ?? firstSegmentStartTime
                ?? request.recordingStartDate
            let resetsRecordingStartOnCancel = meeting?.recordingStartedAt == nil
                && existingRecordingStartTime == nil
                && firstSegmentStartTime == nil
            if var meetingToUpdate = meeting, meetingToUpdate.recordingStartedAt == nil {
                meetingToUpdate.recordingStartedAt = resolvedRecordingStartTime
                try meetingToUpdate.update(db)
            }

            let recordingSession = Self.makeRecordingSession(
                id: request.recordingSessionId,
                meetingId: request.meetingId,
                startedAt: request.recordingStartDate,
                offsetSeconds: max(meeting?.duration ?? 0, Self.nextOffsetSeconds(
                    sessions: previousSessions,
                    firstSegmentStartTime: firstSegmentStartTime,
                    lastSegmentEndTime: lastSegmentEndTime
                )),
                transcriptionMode: request.transcriptionMode
            )
            try recordingSession.insert(db)
            try TranscriptRecord.beginLive(recordingSession, liveDraft: request.liveDraft, in: db)
            return AppendResult(
                recordingSession: recordingSession,
                existingSegmentIds: Set(segments.map { $0["id"] as UUID }),
                previousRecordingSessions: previousSessions,
                resolvedRecordingStartTime: resolvedRecordingStartTime,
                resetsRecordingStartOnCancel: resetsRecordingStartOnCancel
            )
        }
    }

    private static func nextOffsetSeconds(
        sessions: [RecordingSessionRecord],
        firstSegmentStartTime: Date?,
        lastSegmentEndTime: Date?
    ) -> TimeInterval {
        let sessionDuration = sessions.reduce(0) { total, session in
            total + (
                session.duration
                    ?? session.endedAt.map { max(0, $0.timeIntervalSince(session.startedAt)) }
                    ?? 0
            )
        }
        if sessionDuration > 0 {
            return sessionDuration
        }
        guard let firstSegmentStartTime, let lastSegmentEndTime else { return 0 }
        return max(0, lastSegmentEndTime.timeIntervalSince(firstSegmentStartTime))
    }

    private static func makeRecordingSession(
        id: UUID,
        meetingId: UUID,
        startedAt: Date,
        offsetSeconds: TimeInterval,
        transcriptionMode: TranscriptionMode
    ) -> RecordingSessionRecord {
        RecordingSessionRecord(
            id: id,
            meetingId: meetingId,
            startedAt: startedAt,
            endedAt: nil,
            duration: nil,
            offsetSeconds: offsetSeconds,
            createdAt: startedAt,
            updatedAt: startedAt,
            transcriptionMode: transcriptionMode
        )
    }

    package func cancel(
        sessionId: UUID,
        meetingId: UUID,
        createsMeeting: Bool,
        resetsRecordingStartOnCancel: Bool,
        recordingStartedAt: Date
    ) async throws {
        try await database.write { db in
            if createsMeeting {
                _ = try MeetingRecord.deleteOne(db, key: meetingId)
            } else {
                _ = try TranscriptSegmentRecord
                    .filter(Column("sessionId") == sessionId)
                    .deleteAll(db)
                _ = try RecordingSessionRecord.deleteOne(db, key: sessionId)
                if resetsRecordingStartOnCancel {
                    try db.execute(
                        sql: """
                        UPDATE meetings
                        SET recordingStartedAt = NULL
                        WHERE id = ?
                          AND recordingStartedAt = ?
                          AND NOT EXISTS (
                              SELECT 1
                              FROM recording_sessions
                              WHERE recording_sessions.meetingId = meetings.id
                                AND \(RecordingSessionRecord.hasRecordingEvidenceSQL)
                          )
                        """,
                        arguments: [meetingId, recordingStartedAt]
                    )
                }
                guard try MeetingRecord.exists(db, key: meetingId) else { return }
                try TranscriptRecord.finishLive(meetingId: meetingId, sessionId: sessionId, at: Date(), in: db)
            }
        }
    }

    package struct FinishRequest: Sendable {
        package let recordingSessionId: UUID
        package let meetingId: UUID
        package let endedAt: Date
        package let duration: TimeInterval
        package let persistsStreamingSegments: Bool

        package init(recordingSessionId: UUID, meetingId: UUID, endedAt: Date, duration: TimeInterval, persistsStreamingSegments: Bool) {
            self.recordingSessionId = recordingSessionId
            self.meetingId = meetingId
            self.endedAt = endedAt
            self.duration = duration
            self.persistsStreamingSegments = persistsStreamingSegments
        }
    }

    package func finish(
        _ request: FinishRequest
    ) async throws -> RecordingSessionRecord {
        try await database.write { db in
            try RecordingSessionCompletionWriter.finish(
                RecordingSessionCompletionWriter.Request(
                    recordingSessionId: request.recordingSessionId,
                    meetingId: request.meetingId,
                    endedAt: request.endedAt,
                    duration: request.duration,
                    updatedAt: request.endedAt,
                    meetingStatus: request.persistsStreamingSegments ? .ready : nil
                ),
                in: db
            )
        }
    }
}
