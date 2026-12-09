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
    func prepareRecordingStart(
        existingMeetingId: UUID?,
        recordingStartTime: Date
    ) {
        persistenceService = nil
        transcriptionEventPipeline = nil
        liveCaptionEventRelay = nil
        screenshotCapture.stopAutomaticScreenshotCapture()

        if existingMeetingId == nil {
            store.recordingStartTime = recordingStartTime
        }
    }

    func batchRecordingSampleRate(for plan: TranscriptionSessionPlan) -> Double? {
        guard plan.recordsBatchAudio else { return nil }
        return BatchAudioRecordingSession.standardSampleRate
    }

    func prepareAndStartRecordingController(
        _ request: RecordingControllerStartRequest
    ) async throws {
        guard let transcriptionEventPipeline else {
            throw RecordingSessionControllerError.sessionNotPrepared
        }
        await transcriptionEventPipeline.start()
        try await recordingSessionController.prepare(
            RecordingSessionController.PreparationRequest(
                sessionId: request.sessionId,
                startedAt: request.startedAt,
                plan: request.plan,
                locale: request.transcriptionLocale,
                liveRecognitionLocale: request.liveRecognitionLocale,
                sources: controllerSourceConfigurations(),
                batchRecordingFactory: request.meetingId.map {
                    DefaultBatchRecordingSessionFactory(metadata: RecordingAudioMetadataStore(database: request.dbQueue), meetingId: $0)
                },
                batchSampleRate: request.batchSampleRate,
                translateSegment: translationHandler(for: request.liveRecognitionLocale),
                batchScheduler: batch.batchTranscriptionCoordinator
            )
        ) { event in
            await transcriptionEventPipeline.enqueue(event)
        } onRuntimeFailure: { [weak self] source, message, isFatal in
            self?.handleControllerRuntimeFailure(
                source: source,
                message: message,
                isFatal: isFatal,
                recordingSessionId: request.sessionId
            )
        } onAudioLevel: { [weak self] source, level in
            self?.handleControllerAudioLevel(
                source: source,
                level: level,
                recordingSessionId: request.sessionId
            )
        }
        let snapshot = try await recordingSessionController.startPrepared()
        applyControllerSnapshot(snapshot)
        if request.plan.recordsBatchAudio {
            batch.batchTranscriptionState = .recording(sessionId: request.sessionId)
        }
    }

    func canStartRecording(errorMeetingId: UUID?) -> Bool {
        guard hasEnabledAudioSource else {
            recordingStartFailures[errorMeetingId] = L10n.noAudioSourceSelected
            return false
        }
        return true
    }

    func markRecordingStarted(recordingSessionId: UUID, errorMeetingId: UUID?) {
        guard recordingLifecycle == .starting(recordingSessionId) else { return }
        recordingStartFailures[errorMeetingId] = nil
        recordingLifecycle = .recording(recordingSessionId)
        startingMicrophoneSelection = nil
        startingSystemAudioEnabled = nil
        startingTranscriptionLocaleIdentifier = nil
        startingLiveSubtitleLocaleIdentifier = nil
        isListening = true
        setErrorMessage(pendingStartWarnings.isEmpty ? nil : pendingStartWarnings.joined(separator: "\n"), meetingId: recordingErrorMeetingId)
        pendingStartWarnings = []
        screenshotCapture.syncAutomaticScreenshotCaptureState()
    }

    func startPersistence(_ request: PersistenceStartRequest) async throws {
        let transcriptStore = store
        if let existingMeetingId = request.existingMeetingId {
            let service = try await MeetingPersistenceService.createAppending(
                dbQueue: request.dbQueue,
                existingMeetingId: existingMeetingId,
                recordingStartDate: request.recordingStartTime,
                recordingSessionId: request.recordingSessionId,
                transcriptionMode: request.transcriptionMode,
                persistencePolicy: request.persistencePolicy
            )
            if !service.previousRecordingSessions.isEmpty {
                transcriptStore.loadRecordingSessions(service.previousRecordingSessions.map(RecordingSessionTimeline.init))
            }
            transcriptStore.recordingStartTime = service.recordingStartTime
            transcriptStore.upsertRecordingSession(RecordingSessionTimeline(from: service.recordingSession))
            persistenceService = service

            installTranscriptionEventPipeline(persistenceService: service)
            currentMeetingId = existingMeetingId
            store.attachPagingContext(
                meetingId: existingMeetingId,
                loader: TranscriptPageLoader(dbQueue: request.dbQueue)
            )
            return
        }

        let initialName = request.draftMeeting?.title.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? request.initialMeetingName.trimmingCharacters(in: .whitespacesAndNewlines)
        let service = try await MeetingPersistenceService.createNew(
            dbQueue: request.dbQueue,
            recordingStartTime: transcriptStore.recordingStartTime ?? .now,
            workspaceId: request.workspaceId,
            projectId: request.projectId,
            initialName: initialName,
            allowsCalendarSeriesProjectInheritance: request.draftMeeting?.allowsCalendarSeriesProjectInheritance ?? true,
            calendarEvent: request.draftMeeting?.linkedCalendarEvent,
            recordingSessionId: request.recordingSessionId,
            transcriptionMode: request.transcriptionMode,
            persistencePolicy: request.persistencePolicy
        )
        transcriptStore.upsertRecordingSession(RecordingSessionTimeline(from: service.recordingSession))
        persistenceService = service

        installTranscriptionEventPipeline(persistenceService: service)
        currentMeetingId = service.meetingId
        screenshotCapture.screenshotStore.replace(meetingID: service.meetingId, records: [])
        store.attachPagingContext(
            meetingId: service.meetingId,
            loader: TranscriptPageLoader(dbQueue: request.dbQueue)
        )

        let projectWasInherited = service.projectId != request.projectId
        currentProjectId = service.projectId
        if let projectName = service.projectName {
            currentProjectURL = currentWorkspaceURL?.appending(path: projectName, directoryHint: .isDirectory)
            currentProjectName = projectName
        } else if projectWasInherited {
            currentProjectURL = nil
            currentProjectName = nil
        }
    }

    func installTranscriptionEventPipeline(persistenceService: MeetingPersistenceService) {
        let recordingTranscriptStore = store
        let liveCaptionEventRelay = LiveCaptionEventRelay { [weak self] events in
            for event in events {
                self?.handleObservedTranscriptionEvent(event)
            }
        }

        self.liveCaptionEventRelay = liveCaptionEventRelay
        transcriptionEventPipeline = TranscriptionEventPipeline(
            uiSink: { [weak self] events in
                for event in events {
                    self?.handleTranscriptProjectionEvent(event)
                }
            },
            eventObserver: { event in
                await liveCaptionEventRelay.enqueue(event)
            },
            uiReloadSink: { [weak recordingTranscriptStore] in
                guard let recordingTranscriptStore else { return }
                _ = await recordingTranscriptStore.reloadLatestAfterUICompaction()
            },
            persistenceSink: { events in
                try await persistenceService.persist(events)
            },
            persistenceFlushSink: {
                try await persistenceService.flushPendingTranscriptEvents()
            },
            persistenceResetSink: {
                try await persistenceService.reset()
            }
        )
    }

    func completePersistenceStart(existingMeetingId: UUID?, activeDraftMeeting: DraftMeeting?) {
        guard existingMeetingId == nil else { return }
        if let activeDraftMeeting, let currentMeetingId {
            pendingDraftMaterializations.append(DraftMeetingMaterialization(
                draftID: activeDraftMeeting.id,
                meetingID: currentMeetingId
            ))
        }
        if activeDraftMeeting == nil, draftMeeting != nil {
            notes.reset()
        }
        draftMeeting = nil
        notes.beginAutoSave()
        if activeDraftMeeting != nil {
            details.saveNoteImmediately()
        }
    }

    func consumeDraftMaterializations() -> [DraftMeetingMaterialization] {
        defer { pendingDraftMaterializations.removeAll() }
        return pendingDraftMaterializations
    }

    func handleRecordingStartFailure(
        _ error: Error,
        recordingSessionId: UUID,
        rollbackState: RecordingStartRollbackState,
        existingMeetingId: UUID?,
        errorMeetingId: UUID?,
        meetingScope: UsageTelemetryEvent.MeetingScope,
        previousBatchTranscriptionState: BatchTranscriptionState?
    ) async {
        guard recordingLifecycle == .starting(recordingSessionId) else { return }
        let mode = UsageTelemetryEvent.TranscriptionModeValue(activeTranscriptionMode ?? .realtime)
        let sources = UsageTelemetryEvent.AudioSources(sources: activeControllerSources)
            ?? requestedTelemetryAudioSources()
        if let sources {
            usageTelemetryReporter(.recording(
                .failed(.start),
                mode: mode,
                sources: sources,
                meetingScope: meetingScope,
                duration: nil
            ))
        }
        if mode == .realtime {
            usageTelemetryReporter(.transcription(.failed(.start), mode: mode))
        }
        FeatureErrorReporter.capture(error, context: ["source": "startListening"])
        await recordingSessionController.abort()
        let stoppingLiveCaptionEventRelay = liveCaptionEventRelay
        if let transcriptionEventPipeline {
            do {
                try await transcriptionEventPipeline.finish()
            } catch {
                FeatureErrorReporter.capture(error, context: ["source": "startTranscriptionPersistence"])
            }
        }
        await stoppingLiveCaptionEventRelay?.finish()
        transcriptionEventPipeline = nil
        liveCaptionEventRelay = nil
        screenshotCapture.stopAutomaticScreenshotCapture()
        await persistenceService?.cancel()
        persistenceService = nil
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
        store.clear()
        store.loadSegments(rollbackState.segments)
        store.loadRecordingSessions(rollbackState.recordingSessions)
        store.recordingStartTime = rollbackState.recordingStartTime
        recordingLifecycle = .idle
        batch.batchTranscriptionState = previousBatchTranscriptionState
        if existingMeetingId == nil {
            if let currentMeetingId {
                setErrorMessage(nil, meetingId: currentMeetingId)
            }
            currentMeetingId = nil
        }
        if let preservedDraftContext = rollbackState.preservedDraftContext {
            let restoredDraftMeeting: DraftMeeting = if let draftMeeting,
                                                        draftMeeting.id == preservedDraftContext.meeting.id {
                draftMeeting
            } else {
                preservedDraftContext.meeting
            }
            draftMeeting = restoredDraftMeeting
            currentProjectURL = restoredDraftMeeting.projectURL
            currentProjectId = restoredDraftMeeting.projectId
            currentProjectName = restoredDraftMeeting.projectName
            currentWorkspaceURL = preservedDraftContext.workspaceURL
            currentDbQueue = preservedDraftContext.dbQueue
            notes.beginAutoSave()
        }
        recordingStartFailures[errorMeetingId] = error.localizedDescription
    }

    // MARK: - Recording Control

    func prepareActiveTranscriptionPlan(_ plan: TranscriptionSessionPlan, sessionID: UUID) {
        activeTranscriptionMode = plan.finalMode
        activeTranscriptionPlan = plan
        activeRecordingSessionId = sessionID
        setActiveControllerSources([])
        if plan.liveSubtitlesEnabled {
            liveCaptionStore.start(sessionId: sessionID)
        } else {
            liveCaptionStore.clear()
        }
    }

    func processingSnapshot(
        workspace: WorkspaceRecord, plan: TranscriptionSessionPlan, locale: Locale
    ) -> RecordingProcessing {
        let preferences = AccountInferenceSettings(workspace: workspace, defaults: self.settings.preferences.defaults)
            .generationSettings(outputLanguage: workspace.generationSettings.outputLanguage)
        let options = SummaryGenerationOptions(
            exportOptions: .init(exportsToWorkspace: settings.exportBatchSummaryToWorkspace),
            detailLevel: preferences.summary.detailLevel
        )
        let generationSettings = SummaryGenerationSettings.current(self.settings, detailLevel: options.detailLevel, workspace: workspace)
        let method: RecordingProcessingMethod = .transcript
        let localSettings = settings
        let languageCandidates = BatchLanguageDetectionCandidateResolver.candidates(
            scope: localSettings.appLanguageScope,
            enabledLocaleIdentifiers: localSettings.enabledLanguageIdentifiers,
            supportedLocales: supportedLocales
        ).snapshot
        return RecordingProcessing(
            id: .v7(), automatic: preferences.automaticProcessing,
            liveDraft: plan.liveTranscriptDraftEnabled, localeIdentifier: locale.identifier,
            automaticLanguageDetection: localSettings.automaticTranscriptionLanguageDetectionEnabled,
            automaticLanguageCandidates: languageCandidates,
            method: method, options: options, generationSettings: generationSettings,
            workspaceSettings: preferences, summaryMode: .local
        )
    }

    /// 新規文字起こしで録音を開始する。
    func startListening(
        dbQueue: any WriteDatabase,
        projectURL: URL?,
        workspaceId: UUID,
        projectId: UUID?,
        projectName: String? = nil,
        workspaceURL: URL?,
        initialMeetingName: String = "",
        usesDraftMeeting: Bool = true,
        recordingTrigger: UsageTelemetryEvent.RecordingTrigger? = nil,
        appendingTo existingMeetingId: UUID? = nil,
        reservation: RecordingStartReservation? = nil
    ) async {
        guard let startReservation = resolveRecordingStartReservation(reservation) else { return }
        defer { releaseRecordingStart(startReservation) }
        let requestedDraftMeetingId = usesDraftMeeting ? draftMeeting?.id : nil
        let errorMeetingId = existingMeetingId ?? requestedDraftMeetingId
        guard await retryFailedPersistenceIfNeeded() else { return }
        if let error = await details.finishMeetingEdits() {
            setErrorMessage(error, meetingId: errorMeetingId)
            return
        }
        let existingMeetingId = existingMeetingId ?? (currentMeetingId == requestedDraftMeetingId ? currentMeetingId : nil)
        await refreshDefaultInputDevice()
        guard recordingLifecycle == .idle,
              !isFinalizingRecording,
              !isTerminationRequested,
              canStartRecording(errorMeetingId: errorMeetingId) else { return }
        let activeDraftMeeting = draftMeeting.flatMap { $0.id == requestedDraftMeetingId ? $0 : nil }
        let previousBatchTranscriptionState = batch.batchTranscriptionState
        let preservedDraftContext = preservedDraftForRecordingStart(usesDraftMeeting: usesDraftMeeting)

        (currentProjectURL, currentProjectId, currentProjectName) = (projectURL, projectId, projectName)
        (currentWorkspaceURL, currentDbQueue) = (workspaceURL, dbQueue)
        summaries.resetSummaryState()

        let recordingSessionId = UUID.v7()
        let rollbackState = captureRecordingStartRollback(preservedDraftContext: preservedDraftContext)
        var meetingScope: UsageTelemetryEvent.MeetingScope = rollbackState.recordingSessions.isEmpty ? .new : .continued
        markRecordingStarting(recordingSessionId)
        let transcriptionMode = TranscriptionMode.batch
        do {
            let configuration = try await prepareStartPlan(database: dbQueue, workspaceId: workspaceId, sessionId: recordingSessionId)

            let recordingStartTime = Date.now
            prepareRecordingStart(
                existingMeetingId: existingMeetingId,
                recordingStartTime: recordingStartTime
            )

            try await startPersistence(
                PersistenceStartRequest(
                    dbQueue: dbQueue,
                    workspaceId: workspaceId,
                    projectId: projectId,
                    existingMeetingId: existingMeetingId,
                    recordingStartTime: recordingStartTime,
                    recordingSessionId: recordingSessionId,
                    transcriptionMode: transcriptionMode,
                    persistencePolicy: configuration.plan.persistsRealtimeTranscript ? .streaming : .deferred,
                    draftMeeting: activeDraftMeeting,
                    initialMeetingName: initialMeetingName
                )
            )
            try await RecordingProcessingStore(database: dbQueue).saveForRecordingStart(
                processing: configuration.processing,
                sessionId: recordingSessionId
            )
            meetingScope = persistenceService?.isFirstRecordingSession == true ? .new : .continued
            try await prepareAndStartRecordingController(RecordingControllerStartRequest(
                dbQueue: dbQueue,
                meetingId: currentMeetingId,
                sessionId: recordingSessionId,
                startedAt: recordingStartTime,
                plan: configuration.plan,
                transcriptionLocale: configuration.transcriptionLocale,
                liveRecognitionLocale: configuration.liveRecognitionLocale,
                batchSampleRate: configuration.batchSampleRate
            ))

            try await finishStartingLiveConfiguration(configuration.plan, recordingSessionId: recordingSessionId)

            completePersistenceStart(
                existingMeetingId: existingMeetingId,
                activeDraftMeeting: activeDraftMeeting
            )
            markRecordingStarted(recordingSessionId: recordingSessionId, errorMeetingId: errorMeetingId)
            reportRecordingStarted(mode: transcriptionMode, meetingScope: meetingScope, trigger: recordingTrigger)
        } catch {
            await handleRecordingStartFailure(
                error,
                recordingSessionId: recordingSessionId,
                rollbackState: rollbackState,
                existingMeetingId: existingMeetingId,
                errorMeetingId: errorMeetingId,
                meetingScope: meetingScope,
                previousBatchTranscriptionState: previousBatchTranscriptionState
            )
        }
    }

    func reserveRecordingStart() -> RecordingStartReservation? {
        guard recordingLifecycle == .idle,
              !isRecordingStartPending,
              !isFinalizingRecording,
              !isTerminationRequested,
              !settings.restoreState.isPreparing else { return nil }
        let reservation = RecordingStartReservation(id: .v7())
        activeRecordingStartReservation = reservation
        isRecordingStartPending = true
        return reservation
    }

    func releaseRecordingStart(_ reservation: RecordingStartReservation) {
        guard activeRecordingStartReservation == reservation else { return }
        if !isListening {
            screenshotCapture.meetingWindowSelectionTask?.cancel()
        }
        activeRecordingStartReservation = nil
        isRecordingStartPending = false
    }

    private func resolveRecordingStartReservation(_ reservation: RecordingStartReservation?) -> RecordingStartReservation? {
        if let reservation {
            guard activeRecordingStartReservation == reservation else { return nil }
            return reservation
        } else {
            guard let reservation = reserveRecordingStart() else { return nil }
            return reservation
        }
    }

    private func finishStartingLiveConfiguration(_ transcriptionPlan: TranscriptionSessionPlan, recordingSessionId: UUID) async throws {
        _ = try await reconcileStartingLiveConfiguration(
            transcriptionPlan,
            recordingSessionId: recordingSessionId
        )
        await transcriptionEventPipeline?.flushUI()
        try ensureSessionIsActive(recordingSessionId)

        if let failure = pendingRealtimeRecognitionFailure {
            throw RecordingPipelineFailure(message: failure.message)
        }
    }

}
