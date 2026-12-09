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

package extension RecordingStore {
    func stopListening() {
        guard case let .recording(activeSessionId) = recordingLifecycle,
              isListening,
              !isFinalizingRecording else { return }

        recordingLifecycle = .stopping(activeSessionId)
        recordingAudioLevelStore.reset()
        finalizingMeetingId = recordingMeetingId
        isFinalizingRecording = true
        let automaticScreenshotStopTask = screenshotCapture.stopAutomaticScreenshotCapture()
        let configurationTasks = Array(recordingConfigurationTasks.values)
        configurationTasks.forEach { $0.cancel() }
        recordingConfigurationTasks.removeAll()
        isListening = false
        screenshotCapture.finishRecordingSelection()

        // ナビゲーション済みの場合、録音コンテキストからデータを取得
        let ctx = recordingContext
        let activeStore = ctx?.store ?? store
        let stopContext = RecordingStopContext(
            configurationTasks: configurationTasks,
            automaticScreenshotStopTask: automaticScreenshotStopTask,
            store: activeStore,
            meetingId: ctx?.meetingId ?? currentMeetingId,
            projectName: ctx?.projectName ?? selectedProjectName,
            workspaceURL: ctx?.workspaceURL ?? currentWorkspaceURL,
            dbQueue: ctx?.dbQueue ?? currentDbQueue,
            recordingStart: activeStore.timeBase,
            transcriptionMode: activeTranscriptionMode ?? .realtime,
            telemetry: activeRecordingTelemetryContext,
            recordingSessionId: persistenceService?.recordingSessionId
        )

        recordingStopTask = Task { [weak self] in
            guard let self else { return }
            await self.finishRecordingStop(stopContext)
            self.recordingStopTask = nil
        }
    }

    func finishRecordingStop(_ context: RecordingStopContext) async {
        var stopResult: RecordingSessionController.StopResult?
        var firstFailureMessage: String?
        var recordingFailureStage = context.telemetry?.recordingFailureStage
        var transcriptionFailureStage = context.telemetry?.transcriptionFailureStage
        do {
            stopResult = try await recordingSessionController.stop()
            if context.transcriptionMode != .batch {
                firstFailureMessage = stopResult?.captureFailureMessage
            }
            if stopResult?.captureFailureMessage != nil {
                recordingFailureStage = recordingFailureStage ?? .capture
                if context.transcriptionMode == .realtime {
                    transcriptionFailureStage = transcriptionFailureStage ?? .transcription
                }
            }
            if context.transcriptionMode == .batch, stopResult?.batchRecordingSucceeded != true {
                recordingFailureStage = recordingFailureStage ?? .persistence
            }
        } catch {
            firstFailureMessage = error.localizedDescription
            recordingFailureStage = recordingFailureStage ?? .stop
            if context.transcriptionMode == .realtime {
                transcriptionFailureStage = transcriptionFailureStage ?? .transcription
            }
            FeatureErrorReporter.capture(error, context: ["source": "stopRecordingSession"])
            await recordingSessionController.abort()
        }
        for task in context.configurationTasks {
            await task.value
        }
        let stoppingPipeline = transcriptionEventPipeline
        let stoppingLiveCaptionEventRelay = liveCaptionEventRelay
        if let stoppingPipeline {
            do {
                try await stoppingPipeline.finish()
            } catch {
                firstFailureMessage = firstFailureMessage ?? error.localizedDescription
                recordingFailureStage = recordingFailureStage ?? .persistence
                transcriptionFailureStage = transcriptionFailureStage ?? .persistence
                FeatureErrorReporter.capture(error, context: ["source": "stopTranscriptionPersistence"])
            }
        }
        await stoppingLiveCaptionEventRelay?.finish()
        transcriptionEventPipeline = nil
        liveCaptionEventRelay = nil
        let stoppingPersistenceService = persistenceService
        let persistenceResult = await stoppingPersistenceService?.stop()
            ?? .failure(message: L10n.recordingSessionNotActive)
        if persistenceResult.succeeded {
            stoppingPersistenceService.map {
                context.store.upsertRecordingSession(RecordingSessionTimeline(from: $0.recordingSession))
            }
            await stoppingPipeline?.notifyPersistenceRecoveredAfterFinish()
        }
        await context.automaticScreenshotStopTask.value
        if let meetingID = context.meetingId, let dbQueue = context.dbQueue {
            await liveCanvas.recordingDidStop(meetingID: meetingID, dbQueue: dbQueue, saved: persistenceResult.succeeded)
        }
        retainFailedPersistence(
            persistenceResult,
            service: stoppingPersistenceService,
            pipeline: stoppingPipeline,
            transcriptStore: context.store,
            mode: context.transcriptionMode,
            recordingFailureStage: &recordingFailureStage,
            transcriptionFailureStage: &transcriptionFailureStage
        )
        persistenceService = nil
        recordingContext = nil
        firstFailureMessage = firstFailureMessage ?? persistenceResult.failureMessage
        if let firstFailureMessage {
            setErrorMessage(firstFailureMessage, meetingId: context.meetingId)
        }
        await recordingSessionController.completeStop()
        clearStoppedRecordingState()

        reportStoppedRecording(context, recordingFailureStage: recordingFailureStage, transcriptionFailureStage: transcriptionFailureStage)

        await finishStoppedRecording(context, stopResult: stopResult, persistenceResult: persistenceResult)
    }

    func exportStoppedRecording(_ context: RecordingStopContext) async {
        var segments = context.store.segments
        let recordingSessions = context.store.recordingSessions
        if currentMeetingId == context.meetingId, !segments.isEmpty {
            currentMeetingHasTranscriptSegments = true
        }
        guard let workspaceURL = context.workspaceURL, let meetingId = context.meetingId else { return }
        if let dbQueue = context.dbQueue {
            do {
                segments = try await mergedSegmentsForExport(meetingId: meetingId, dbQueue: dbQueue, activeSegments: segments)
            } catch {
                setErrorMessage(L10n.textContentFailed, meetingId: meetingId)
                return
            }
            if currentMeetingId == meetingId {
                currentMeetingHasTranscriptSegments = !segments.isEmpty
            }
        }
        guard !segments.isEmpty else { return }
        await exportFiles(
            workspaceURL: workspaceURL,
            meetingId: meetingId,
            projectName: context.projectName ?? "",
            createdAt: context.recordingStart,
            segments: segments,
            recordingSessions: recordingSessions
        )
    }

    func requestedTelemetryAudioSources() -> UsageTelemetryEvent.AudioSources? {
        var sources: Set<RecordingAudioSource> = []
        if selectedMicrophoneID != nil { sources.insert(.microphone) }
        if startingSystemAudioEnabled ?? isSystemAudioEnabled { sources.insert(.system) }
        return UsageTelemetryEvent.AudioSources(sources: sources)
    }

    func retryFailedPersistenceIfNeeded() async -> Bool {
        guard let failedPersistenceService else { return true }
        let transcriptStore = failedPersistenceTranscriptStore
        let result = await failedPersistenceService.stop()
        guard result.succeeded else {
            setErrorMessage(result.failureMessage, meetingId: failedPersistenceMeetingId)
            return false
        }
        transcriptStore?.upsertRecordingSession(RecordingSessionTimeline(from: failedPersistenceService.recordingSession))
        await failedTranscriptionEventPipeline?.notifyPersistenceRecoveredAfterFinish()
        self.failedPersistenceService = nil
        failedPersistenceTranscriptStore = nil
        failedPersistenceMeetingId = nil
        failedTranscriptionEventPipeline = nil
        return true
    }

    /// Shares one persistence recovery attempt across concurrently starting summary jobs.
    func recoverFailedPersistenceForSummary() async -> String? {
        if let summaryPersistenceRecoveryTask {
            return await summaryPersistenceRecoveryTask.value
        }
        guard let failedPersistenceService else { return nil }
        let transcriptStore = failedPersistenceTranscriptStore
        let failedTranscriptionEventPipeline = failedTranscriptionEventPipeline
        let recoveryTask = Task { () -> String? in
            let result = await failedPersistenceService.stop()
            guard result.succeeded else {
                return result.failureMessage ?? L10n.summaryGenerationFailed
            }
            transcriptStore?.upsertRecordingSession(RecordingSessionTimeline(from: failedPersistenceService.recordingSession))
            await failedTranscriptionEventPipeline?.notifyPersistenceRecoveredAfterFinish()
            return nil
        }
        summaryPersistenceRecoveryTask = recoveryTask
        let failureMessage = await recoveryTask.value
        summaryPersistenceRecoveryTask = nil
        if failureMessage == nil {
            self.failedPersistenceService = nil
            failedPersistenceTranscriptStore = nil
            failedPersistenceMeetingId = nil
            self.failedTranscriptionEventPipeline = nil
        }
        return failureMessage
    }

    func mergedSegmentsForExport(
        meetingId: UUID,
        dbQueue: any WriteDatabase,
        activeSegments: [TranscriptSegment]
    ) async throws -> [TranscriptSegment] {
        let persistedSegments = try await TextContentAccess.withContent(meetingId: meetingId, entities: [.transcript], dbQueue: dbQueue) {
            try await FullTranscriptLoader.segments(meetingId: meetingId, dbQueue: dbQueue)
        }
        var segmentsById = Dictionary(uniqueKeysWithValues: persistedSegments.map { ($0.id, $0) })
        for segment in activeSegments {
            segmentsById[segment.id] = segment
        }
        return segmentsById.values.sorted { lhs, rhs in
            if lhs.startTime == rhs.startTime {
                return lhs.id.uuidString < rhs.id.uuidString
            }
            return lhs.startTime < rhs.startTime
        }
    }

    private func clearStoppedRecordingState() {
        activeTranscriptionMode = nil
        activeTranscriptionPlan = nil
        activeRecordingSessionId = nil
        activeRecordingTelemetryContext = nil
        setActiveControllerSources([])
        pendingRealtimeRecognitionFailure = nil
        pendingStartWarnings = []
        startingMicrophoneSelection = nil
        startingSystemAudioEnabled = nil
        startingTranscriptionLocaleIdentifier = nil
        startingLiveSubtitleLocaleIdentifier = nil
        liveCaptionStore.clear()
        recordingLifecycle = .idle
        isFinalizingRecording = false
        finalizingMeetingId = nil
    }

    private func reportStoppedRecording(
        _ context: RecordingStopContext,
        recordingFailureStage: UsageTelemetryEvent.RecordingFailureStage?,
        transcriptionFailureStage: UsageTelemetryEvent.TranscriptionFailureStage?
    ) {
        if var telemetry = context.telemetry {
            telemetry.recordingFailureStage = recordingFailureStage
            telemetry.transcriptionFailureStage = transcriptionFailureStage
            let recordingSession = context.recordingSessionId.flatMap { sessionID in
                context.store.recordingSessions.first { $0.id == sessionID }
            }
            let recordingDuration = recordingSession.flatMap { session in
                session.endedAt.map { max(0, $0.timeIntervalSince(session.startedAt)) }
            }
            telemetry.terminalEvents(recordingDuration: recordingDuration).forEach(usageTelemetryReporter)
        }
    }

    private func retainFailedPersistence(
        _ persistenceResult: MeetingPersistenceStopResult,
        service stoppingPersistenceService: MeetingPersistenceService?,
        pipeline stoppingPipeline: TranscriptionEventPipeline?,
        transcriptStore: TranscriptStore,
        mode: TranscriptionMode,
        recordingFailureStage: inout UsageTelemetryEvent.RecordingFailureStage?,
        transcriptionFailureStage: inout UsageTelemetryEvent.TranscriptionFailureStage?
    ) {
        failedPersistenceService = persistenceResult.succeeded ? nil : stoppingPersistenceService
        failedPersistenceTranscriptStore = failedPersistenceService.map { _ in transcriptStore }
        failedPersistenceMeetingId = persistenceResult.succeeded ? nil : stoppingPersistenceService?.meetingId
        failedTranscriptionEventPipeline = persistenceResult.succeeded ? nil : stoppingPipeline
        if !persistenceResult.succeeded {
            recordingFailureStage = recordingFailureStage ?? .persistence
            if mode == .realtime {
                transcriptionFailureStage = transcriptionFailureStage ?? .persistence
            }
        }
    }

    private func finishStoppedRecording(
        _ context: RecordingStopContext, stopResult: RecordingSessionController.StopResult?, persistenceResult: MeetingPersistenceStopResult
    ) async {
        if context.transcriptionMode == .batch, let recordingSessionId = context.recordingSessionId {
            await batch.finishStoppedBatchRecording(
                recordingSessionId: recordingSessionId,
                stopResult: stopResult,
                persistenceResult: persistenceResult,
                meetingId: context.meetingId,
                workspaceURL: context.workspaceURL,
                dbQueue: context.dbQueue
            )
            return
        }

        await exportStoppedRecording(context)
    }

}
