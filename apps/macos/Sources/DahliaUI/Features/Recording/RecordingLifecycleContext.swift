import AppKit
import CoreAudio
import CoreMedia
import DahliaAI
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Observation
import Speech
import SwiftUI
import UniformTypeIdentifiers

let recordingStoreLogger = AppLogger(category: "RecordingStore")

package typealias SummaryJobSleeper = @Sendable (Duration) async throws -> Void
package typealias SummaryDocumentLoader = @MainActor (UUID, any WriteDatabase) async throws -> SummaryDocument?

package struct PersistenceStartRequest {
    package let dbQueue: any WriteDatabase
    package let workspaceId: UUID
    package let projectId: UUID?
    package let existingMeetingId: UUID?
    package let recordingStartTime: Date
    package let recordingSessionId: UUID
    package let transcriptionMode: TranscriptionMode
    package let persistencePolicy: TranscriptPersistencePolicy
    package let draftMeeting: DraftMeeting?
    package let initialMeetingName: String

    package init(
        dbQueue: any WriteDatabase,
        workspaceId: UUID,
        projectId: UUID? = nil,
        existingMeetingId: UUID? = nil,
        recordingStartTime: Date,
        recordingSessionId: UUID,
        transcriptionMode: TranscriptionMode,
        persistencePolicy: TranscriptPersistencePolicy,
        draftMeeting: DraftMeeting? = nil,
        initialMeetingName: String
    ) {
        self.dbQueue = dbQueue
        self.workspaceId = workspaceId
        self.projectId = projectId
        self.existingMeetingId = existingMeetingId
        self.recordingStartTime = recordingStartTime
        self.recordingSessionId = recordingSessionId
        self.transcriptionMode = transcriptionMode
        self.persistencePolicy = persistencePolicy
        self.draftMeeting = draftMeeting
        self.initialMeetingName = initialMeetingName
    }
}

package struct RecordingStartRollbackState {
    package let segments: [TranscriptSegment]
    package let recordingSessions: [RecordingSessionTimeline]
    package let recordingStartTime: Date?
    package let preservedDraftContext: PreservedDraftContext?

    package init(
        segments: [TranscriptSegment],
        recordingSessions: [RecordingSessionTimeline],
        recordingStartTime: Date? = nil,
        preservedDraftContext: PreservedDraftContext? = nil
    ) {
        self.segments = segments
        self.recordingSessions = recordingSessions
        self.recordingStartTime = recordingStartTime
        self.preservedDraftContext = preservedDraftContext
    }
}

package struct PreservedDraftContext {
    package let meeting: DraftMeeting
    package let workspaceURL: URL?
    package let dbQueue: (any WriteDatabase)?

    package init(meeting: DraftMeeting, workspaceURL: URL? = nil, dbQueue: (any WriteDatabase)? = nil) {
        self.meeting = meeting
        self.workspaceURL = workspaceURL
        self.dbQueue = dbQueue
    }
}

package struct RecordingStopContext {
    package let configurationTasks: [Task<Void, Never>]
    package let automaticScreenshotStopTask: Task<Void, Never>
    package let store: TranscriptStore
    package let meetingId: UUID?
    package let projectName: String?
    package let workspaceURL: URL?
    package let dbQueue: (any WriteDatabase)?
    package let recordingStart: Date
    package let transcriptionMode: TranscriptionMode
    package let telemetry: RecordingTelemetryContext?
    package let recordingSessionId: UUID?

    package init(
        configurationTasks: [Task<Void, Never>],
        automaticScreenshotStopTask: Task<Void, Never>,
        store: TranscriptStore,
        meetingId: UUID? = nil,
        projectName: String? = nil,
        workspaceURL: URL? = nil,
        dbQueue: (any WriteDatabase)? = nil,
        recordingStart: Date,
        transcriptionMode: TranscriptionMode,
        telemetry: RecordingTelemetryContext? = nil,
        recordingSessionId: UUID? = nil
    ) {
        self.configurationTasks = configurationTasks
        self.automaticScreenshotStopTask = automaticScreenshotStopTask
        self.store = store
        self.meetingId = meetingId
        self.projectName = projectName
        self.workspaceURL = workspaceURL
        self.dbQueue = dbQueue
        self.recordingStart = recordingStart
        self.transcriptionMode = transcriptionMode
        self.telemetry = telemetry
        self.recordingSessionId = recordingSessionId
    }
}

package struct RecordingTelemetryContext {
    package let mode: UsageTelemetryEvent.TranscriptionModeValue
    package let audioSources: UsageTelemetryEvent.AudioSources
    package let meetingScope: UsageTelemetryEvent.MeetingScope
    package let trigger: UsageTelemetryEvent.RecordingTrigger?
    package var recordingFailureStage: UsageTelemetryEvent.RecordingFailureStage?
    package var transcriptionFailureStage: UsageTelemetryEvent.TranscriptionFailureStage?

    package func terminalEvents(recordingDuration: TimeInterval?) -> [UsageTelemetryEvent] {
        let recordingLifecycle: UsageTelemetryEvent.Lifecycle<UsageTelemetryEvent.RecordingFailureStage> =
            recordingFailureStage.map { .failed($0) } ?? .completed
        var events: [UsageTelemetryEvent] = [
            .recording(
                recordingLifecycle,
                mode: mode,
                sources: audioSources,
                meetingScope: meetingScope,
                duration: recordingLifecycle == .completed ? recordingDuration : nil,
                trigger: trigger
            ),
        ]
        if mode == .realtime {
            let transcriptionLifecycle: UsageTelemetryEvent
                .Lifecycle<UsageTelemetryEvent.TranscriptionFailureStage> =
                transcriptionFailureStage.map { .failed($0) } ?? .completed
            events.append(.transcription(transcriptionLifecycle, mode: mode))
        }
        return events
    }

    package init(
        mode: UsageTelemetryEvent.TranscriptionModeValue,
        audioSources: UsageTelemetryEvent.AudioSources,
        meetingScope: UsageTelemetryEvent.MeetingScope,
        trigger: UsageTelemetryEvent.RecordingTrigger? = nil,
        recordingFailureStage: UsageTelemetryEvent.RecordingFailureStage? = nil,
        transcriptionFailureStage: UsageTelemetryEvent.TranscriptionFailureStage? = nil
    ) {
        self.mode = mode
        self.audioSources = audioSources
        self.meetingScope = meetingScope
        self.trigger = trigger
        self.recordingFailureStage = recordingFailureStage
        self.transcriptionFailureStage = transcriptionFailureStage
    }
}

package struct RecordingControllerStartRequest {
    package let dbQueue: any WriteDatabase
    package let meetingId: UUID?
    package let sessionId: UUID
    package let startedAt: Date
    package let plan: TranscriptionSessionPlan
    package let transcriptionLocale: Locale
    package let liveRecognitionLocale: Locale
    package let batchSampleRate: Double?

    package init(
        dbQueue: any WriteDatabase,
        meetingId: UUID? = nil,
        sessionId: UUID,
        startedAt: Date,
        plan: TranscriptionSessionPlan,
        transcriptionLocale: Locale,
        liveRecognitionLocale: Locale,
        batchSampleRate: Double? = nil
    ) {
        self.dbQueue = dbQueue
        self.meetingId = meetingId
        self.sessionId = sessionId
        self.startedAt = startedAt
        self.plan = plan
        self.transcriptionLocale = transcriptionLocale
        self.liveRecognitionLocale = liveRecognitionLocale
        self.batchSampleRate = batchSampleRate
    }
}

package enum RecordingLifecycle: Equatable {
    package struct Start: Equatable {
        let sessionId: UUID
        let microphoneSelection: MicrophoneSelection
        let systemAudioEnabled: Bool
        let transcriptionLocale: String
        let liveSubtitleLocale: String
    }

    case idle
    case starting(Start)
    case recording(UUID)
    case stopping(UUID)

    var start: Start? {
        guard case let .starting(start) = self else { return nil }
        return start
    }

    var sessionId: UUID? {
        switch self {
        case .idle: nil
        case let .starting(start): start.sessionId
        case let .recording(id), let .stopping(id): id
        }
    }
}

package struct RecordingPipelineFailure: LocalizedError {
    package let message: String

    package var errorDescription: String? { message }

    package init(message: String) {
        self.message = message
    }
}
