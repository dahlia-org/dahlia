import DahliaDomain
import DahliaFoundation
import Foundation

package enum MeetingPersistenceStopResult {
    case success
    case failure(message: String)

    package var succeeded: Bool {
        if case .success = self {
            return true
        }
        return false
    }

    package var failureMessage: String? {
        guard case let .failure(message) = self else { return nil }
        return message
    }
}

/// Owns durable recording-session state and transcript writes; callers update their UI projections after success.
@MainActor
package final class MeetingPersistenceService {
    private let dbQueue: any WriteDatabase
    package nonisolated let meetingId: UUID
    package nonisolated let recordingSessionId: UUID
    package nonisolated let isFirstRecordingSession: Bool
    package private(set) var projectId: UUID?
    package private(set) var projectName: String?
    package private(set) var recordingSession: RecordingSessionRecord
    package var onRecordingSaved: ((RecordingSessionRecord) -> Void)?
    package let previousRecordingSessions: [RecordingSessionRecord]
    package let recordingStartTime: Date
    private let createsMeeting: Bool
    private let resetsRecordingStartOnCancel: Bool
    private let persistencePolicy: TranscriptPersistencePolicy
    private let now: () -> Date
    private nonisolated let transcriptWriter: TranscriptPersistenceWriter

    private init(
        previousRecordingSessions: [RecordingSessionRecord],
        recordingStartTime: Date,
        dbQueue: any WriteDatabase,
        meetingId: UUID,
        projectId: UUID?,
        projectName: String?,
        recordingSession: RecordingSessionRecord,
        createsMeeting: Bool,
        resetsRecordingStartOnCancel: Bool,
        existingSegmentIds: Set<UUID>,
        persistencePolicy: TranscriptPersistencePolicy,
        now: @escaping () -> Date = { .now }
    ) {
        self.previousRecordingSessions = previousRecordingSessions
        self.recordingStartTime = recordingStartTime
        self.dbQueue = dbQueue
        self.meetingId = meetingId
        self.recordingSessionId = recordingSession.id
        self.projectId = projectId
        self.projectName = projectName
        self.recordingSession = recordingSession
        self.isFirstRecordingSession = createsMeeting || resetsRecordingStartOnCancel
        self.createsMeeting = createsMeeting
        self.resetsRecordingStartOnCancel = resetsRecordingStartOnCancel
        self.persistencePolicy = persistencePolicy
        self.now = now
        self.transcriptWriter = TranscriptPersistenceWriter(
            store: TranscriptWriteStore(database: dbQueue),
            meetingId: meetingId,
            recordingSessionId: recordingSession.id,
            persistencePolicy: persistencePolicy,
            existingSegmentIds: existingSegmentIds
        )
    }

    /// Complete the durable transaction off MainActor before recording runtime starts.
    package static func createNew(
        dbQueue: any WriteDatabase,
        recordingStartTime: Date = .now,
        workspaceId: UUID,
        projectId: UUID?,
        initialName: String,
        allowsCalendarSeriesProjectInheritance: Bool = true,
        calendarEvent: CalendarEvent? = nil,
        recordingSessionId: UUID = .v7(),
        transcriptionMode: TranscriptionMode = .realtime,
        persistencePolicy: TranscriptPersistencePolicy = .streaming,
        now: @escaping () -> Date = { .now }
    ) async throws -> MeetingPersistenceService {
        let meetingId = UUID.v7()
        let startedAt = recordingStartTime
        let prepared = try await RecordingSessionWriteStore(database: dbQueue).createNew(
            RecordingSessionWriteStore.NewRequest(
                meetingId: meetingId,
                recordingSessionId: recordingSessionId,
                workspaceId: workspaceId,
                requestedProjectId: projectId,
                initialName: initialName,
                allowsCalendarSeriesProjectInheritance: allowsCalendarSeriesProjectInheritance,
                calendarEvent: calendarEvent,
                startedAt: startedAt,
                transcriptionMode: transcriptionMode,
                liveDraft: transcriptionMode == .batch && persistencePolicy == .streaming
            )
        )
        return MeetingPersistenceService(
            previousRecordingSessions: [],
            recordingStartTime: startedAt,
            dbQueue: dbQueue,
            meetingId: meetingId,
            projectId: prepared.projectId,
            projectName: prepared.projectName,
            recordingSession: prepared.recordingSession,
            createsMeeting: true,
            resetsRecordingStartOnCancel: false,
            existingSegmentIds: [],
            persistencePolicy: persistencePolicy,
            now: now
        )
    }

    /// 既存 meeting の読込・時刻補正・session insert を一つの非同期 transaction で行う。
    package static func createAppending(
        dbQueue: any WriteDatabase,
        existingMeetingId: UUID,
        recordingStartDate: Date = .now,
        recordingSessionId: UUID = .v7(),
        transcriptionMode: TranscriptionMode = .realtime,
        persistencePolicy: TranscriptPersistencePolicy = .streaming,
        now: @escaping () -> Date = { .now }
    ) async throws -> MeetingPersistenceService {
        let prepared = try await RecordingSessionWriteStore(database: dbQueue).createAppending(
            RecordingSessionWriteStore.AppendRequest(
                meetingId: existingMeetingId,
                recordingSessionId: recordingSessionId,
                recordingStartDate: recordingStartDate,
                transcriptionMode: transcriptionMode,
                liveDraft: transcriptionMode == .batch && persistencePolicy == .streaming
            )
        )

        return MeetingPersistenceService(
            previousRecordingSessions: prepared.previousRecordingSessions,
            recordingStartTime: prepared.resolvedRecordingStartTime,
            dbQueue: dbQueue,
            meetingId: existingMeetingId,
            projectId: nil,
            projectName: nil,
            recordingSession: prepared.recordingSession,
            createsMeeting: false,
            resetsRecordingStartOnCancel: prepared.resetsRecordingStartOnCancel,
            existingSegmentIds: prepared.existingSegmentIds,
            persistencePolicy: persistencePolicy,
            now: now
        )
    }

    package nonisolated func persist(_ event: TranscriptionEvent) async throws {
        try await transcriptWriter.persist(event)
    }

    package nonisolated func persist(_ events: [TranscriptionEvent]) async throws {
        try await transcriptWriter.persist(events)
    }

    package nonisolated func flushPendingTranscriptEvents() async throws {
        try await transcriptWriter.flushPending()
    }

    package nonisolated func persistenceMetricsSnapshot() async -> TranscriptPersistenceWriter.MetricsSnapshot {
        await transcriptWriter.metricsSnapshot()
    }

    /// 最終保存とミーティング完了の記録を行う。
    @discardableResult
    package func stop() async -> MeetingPersistenceStopResult {
        let currentDate = now()
        let duration = max(0, currentDate.timeIntervalSince(recordingSession.startedAt))
        recordingSession.endedAt = currentDate
        recordingSession.duration = duration
        recordingSession.updatedAt = currentDate
        do {
            try await transcriptWriter.flushPending()
            let persistedSession = try await RecordingSessionWriteStore(database: dbQueue).finish(
                RecordingSessionWriteStore.FinishRequest(
                    recordingSessionId: recordingSession.id,
                    meetingId: meetingId,
                    endedAt: currentDate,
                    duration: duration,
                    persistsStreamingSegments: persistencePolicy.persistsStreamingSegments
                )
            )
            recordingSession = persistedSession
            onRecordingSaved?(persistedSession)
            onRecordingSaved = nil
            return .success
        } catch {
            return .failure(message: error.localizedDescription)
        }
    }

    /// 保存済みセグメント追跡をリセットする。
    package func reset() async throws {
        try await transcriptWriter.resetTracking()
    }

    /// 録音開始に失敗したセッションを取り消す。
    package func cancel() async {
        let sessionId = recordingSession.id
        let meetingId = meetingId
        let createsMeeting = createsMeeting
        let resetsRecordingStartOnCancel = resetsRecordingStartOnCancel
        let recordingStartedAt = recordingSession.startedAt
        try? await RecordingSessionWriteStore(database: dbQueue).cancel(
            sessionId: sessionId, meetingId: meetingId, createsMeeting: createsMeeting,
            resetsRecordingStartOnCancel: resetsRecordingStartOnCancel, recordingStartedAt: recordingStartedAt
        )
    }

}
