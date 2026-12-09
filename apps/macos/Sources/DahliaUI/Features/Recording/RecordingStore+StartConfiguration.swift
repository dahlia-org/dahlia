import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Foundation

extension RecordingStore {
    struct StartingTranscriptionConfiguration {
        let plan: TranscriptionSessionPlan
        let processing: RecordingProcessing
        let transcriptionLocale: Locale
        let liveRecognitionLocale: Locale
        let batchSampleRate: Double?
    }

    func preservedDraftForRecordingStart(usesDraftMeeting: Bool) -> PreservedDraftContext? {
        let preservedDraftContext: PreservedDraftContext? = if !usesDraftMeeting, let draftMeeting {
            PreservedDraftContext(
                meeting: draftMeeting,
                workspaceURL: currentWorkspaceURL,
                dbQueue: currentDbQueue
            )
        } else {
            nil
        }
        if preservedDraftContext != nil {
            notes.pauseAutoSave()
        }

        return preservedDraftContext
    }

    func captureRecordingStartRollback(preservedDraftContext: PreservedDraftContext?) -> RecordingStartRollbackState {
        RecordingStartRollbackState(
            segments: store.segments,
            recordingSessions: store.recordingSessions,
            recordingStartTime: store.recordingStartTime,
            preservedDraftContext: preservedDraftContext
        )
    }

    func markRecordingStarting(_ recordingSessionId: UUID) {
        startingMicrophoneSelection = microphoneSelection
        startingSystemAudioEnabled = isSystemAudioEnabled
        startingTranscriptionLocaleIdentifier = transcriptionLocale
        startingLiveSubtitleLocaleIdentifier = liveSubtitleLocale
        recordingLifecycle = .starting(recordingSessionId)
        activeRecordingTelemetryContext = nil
        pendingRealtimeRecognitionFailure = nil
        pendingStartWarnings = []
    }

    func prepareStartPlan(
        database: any WriteDatabase,
        workspaceId: UUID,
        sessionId: UUID
    ) async throws -> StartingTranscriptionConfiguration {
        guard let workspace = try await WorkspaceReadStore(database: database).workspace(id: workspaceId) else {
            throw SummaryWorkflowPreparationError.meetingUnavailable
        }
        var transcriptionPlan = TranscriptionSessionPlan(
            finalMode: TranscriptionMode.batch,
            liveSubtitlesEnabled: settings.liveSubtitleOverlayEnabled,
            // A live Canvas reads the speech this saves while recording.
            liveTranscriptDraftEnabled: AccountInferenceSettings(workspace: workspace, defaults: self.settings.preferences.defaults)
                .liveTranscriptDraft
                || settings.liveCanvasEnabled
        )
        let finalTranscriptionLocale = Locale(identifier: Self.resolvedSupportedLocaleIdentifier(
            preferredIdentifier: settings.transcriptionLocale, supportedLocales: supportedLocales
        ))
        let liveRecognitionLocale = resolvedLiveRecognitionLocale(mode: TranscriptionMode.batch)
        prepareActiveTranscriptionPlan(transcriptionPlan, sessionID: sessionId)
        let processing = processingSnapshot(
            workspace: workspace, plan: transcriptionPlan, locale: finalTranscriptionLocale
        )
        let batchSampleRate = batchRecordingSampleRate(for: transcriptionPlan)
        transcriptionPlan = try await reconcileStartingPlan(
            transcriptionPlan,
            recordingSessionId: sessionId
        )
        activeTranscriptionPlan = transcriptionPlan
        try ensureSessionIsActive(sessionId)

        return StartingTranscriptionConfiguration(
            plan: transcriptionPlan,
            processing: processing,
            transcriptionLocale: finalTranscriptionLocale,
            liveRecognitionLocale: liveRecognitionLocale,
            batchSampleRate: batchSampleRate
        )
    }

    func reportRecordingStarted(
        mode transcriptionMode: TranscriptionMode, meetingScope: UsageTelemetryEvent.MeetingScope, trigger: UsageTelemetryEvent.RecordingTrigger?
    ) {
        let mode = UsageTelemetryEvent.TranscriptionModeValue(transcriptionMode)
        if let sources = UsageTelemetryEvent.AudioSources(sources: activeControllerSources) {
            activeRecordingTelemetryContext = RecordingTelemetryContext(
                mode: mode,
                audioSources: sources,
                meetingScope: meetingScope,
                trigger: trigger
            )
            usageTelemetryReporter(.recording(
                .started,
                mode: mode,
                sources: sources,
                meetingScope: meetingScope,
                duration: nil,
                trigger: trigger
            ))
            if transcriptionMode == .realtime {
                usageTelemetryReporter(.transcription(.started, mode: mode))
            }
        }
        pendingRealtimeRecognitionFailure = nil
    }

}
