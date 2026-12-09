import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation

package extension BatchTranscriptionStore {
    func presentBatchTranscriptionConfirmation() {
        guard !isListening,
              case let .awaitingConfirmation(sessionId) = batchTranscriptionState,
              let meetingId = currentMeetingId else { return }
        guard let dbQueue = currentDbQueue else { return }
        Task { await presentManualBatchTranscription(sessionId: sessionId, meetingId: meetingId, dbQueue: dbQueue) }
    }

    func presentBatchTranscriptionConfirmation(
        sessionId: UUID,
        meetingId: UUID,
        dbQueue: any WriteDatabase
    ) async {
        await presentManualBatchTranscription(sessionId: sessionId, meetingId: meetingId, dbQueue: dbQueue)
    }

    func presentManualBatchTranscription(
        sessionId: UUID,
        meetingId: UUID,
        dbQueue: any WriteDatabase
    ) async {
        guard !isListening else { return }
        do {
            let snapshot = try await BatchTranscriptionPersistenceStore(database: dbQueue).confirmationSnapshot(
                sessionId: sessionId,
                meetingId: meetingId
            )
            guard !isListening else { return }
            if snapshot.session?.isBatchRetranscriptionPending == true,
               !snapshot.pendingRetranscriptionIds.isEmpty {
                presentBatchRetranscriptionConfirmation(
                    sessionId: sessionId,
                    sessionIds: snapshot.pendingRetranscriptionIds,
                    meetingId: meetingId,
                    dbQueue: dbQueue,
                    workspaceURL: snapshot.workspaceURL
                )
                return
            }
            if let json = snapshot.session?.processingJSON,
               let processing = try? JSONDecoder().decode(RecordingProcessing.self, from: Data(json.utf8)),
               processing.stage == .failed || processing.stage == .cancelled {
                try await restoreRecordingProcessing(dbQueue: dbQueue, includingDismissedSessionID: sessionId)
                summaries.summaryGenerationJobs.first { $0.id == processing.id }?.retry?()
                return
            }
            try presentBatchTranscriptionConfirmation(
                sessionId: sessionId,
                meetingId: meetingId,
                suggestedLocaleIdentifier: transcriptionLocale,
                dbQueue: dbQueue,
                workspaceURL: snapshot.workspaceURL,
                processing: snapshot.session?.processingJSON.map { try JSONDecoder().decode(RecordingProcessing.self, from: Data($0.utf8)) }
            )
        } catch {
            setErrorMessage(error.localizedDescription, meetingId: meetingId)
        }
    }

    func postponeBatchTranscription() {
        pendingBatchTranscriptionConfirmation = nil
    }

    func confirmBatchTranscription(
        languageSelection: BatchTranscriptionLanguageSelection,
        generatesSummary: Bool,
        summaryGenerationOptions: SummaryGenerationOptions
    ) {
        guard !isListening,
              let confirmation = pendingBatchTranscriptionConfirmation,
              let coordinator = batchTranscriptionCoordinator else { return }
        let resolvedLanguageSelection = confirmation.isRetranscription ? .automatic : languageSelection
        let resolvedGeneratesSummary = confirmation.isRetranscription ? false : generatesSummary
        let automaticLanguageCandidates = batchTranscriptionAutomaticLanguageCandidates(
            snapshot: confirmation.automaticLanguageCandidateSnapshot
        )
        let selectedAutomaticLanguageCandidates = resolvedLanguageSelection == .automatic
            ? automaticLanguageCandidates.snapshot
            : nil
        let retryConfirmation = BatchTranscriptionConfirmation(
            sessionId: confirmation.sessionId,
            meetingId: confirmation.meetingId,
            suggestedLocaleIdentifier: confirmation.suggestedLocaleIdentifier,
            initialLanguageSelection: resolvedLanguageSelection,
            allowsRecordedLanguageSelection: confirmation.allowsRecordedLanguageSelection,
            automaticLanguageCandidateSnapshot: automaticLanguageCandidates.snapshot,
            purpose: confirmation.purpose,
            initiallyGeneratesSummary: resolvedGeneratesSummary,
            processingMethod: confirmation.processingMethod,
            processingJobID: confirmation.processingJobID,
            summaryGenerationOptions: summaryGenerationOptions,
            projectSelection: makeBatchTranscriptionConfirmationDetails(
                meetingId: confirmation.meetingId,
                dbQueue: batchSummaryContextsBySessionId[confirmation.sessionId]?.dbQueue
            ).projectSelection
        )
        let batchSummaryContext = batchSummaryContextsBySessionId[confirmation.sessionId]
        updatePendingBatchSummaryRequest(
            sessionID: confirmation.sessionId,
            meetingID: confirmation.meetingId,
            options: resolvedGeneratesSummary ? summaryGenerationOptions : nil
        )
        batchSummaryContextsBySessionId.removeValue(forKey: confirmation.sessionId)
        pendingBatchTranscriptionConfirmation = nil
        if currentMeetingId == confirmation.meetingId {
            batchTranscriptionState = .queued(sessionId: confirmation.sessionId)
            retranscribableBatchSessionIds = []
        }

        Task { [weak self] in
            await self?.performBatchTranscriptionConfirmation(.init(
                confirmation: confirmation,
                coordinator: coordinator,
                languageSelection: resolvedLanguageSelection,
                automaticLanguageCandidates: selectedAutomaticLanguageCandidates,
                retryConfirmation: retryConfirmation,
                batchSummaryContext: batchSummaryContext
            ))
        }
    }

    struct BatchTranscriptionConfirmationExecution {
        package let confirmation: BatchTranscriptionConfirmation
        package let coordinator: BatchTranscriptionCoordinator
        package let languageSelection: BatchTranscriptionLanguageSelection
        package let automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?
        package let retryConfirmation: BatchTranscriptionConfirmation
        package let batchSummaryContext: BatchSummaryContext?

        package init(
            confirmation: BatchTranscriptionConfirmation,
            coordinator: BatchTranscriptionCoordinator,
            languageSelection: BatchTranscriptionLanguageSelection,
            automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot? = nil,
            retryConfirmation: BatchTranscriptionConfirmation,
            batchSummaryContext: BatchSummaryContext? = nil
        ) {
            self.confirmation = confirmation
            self.coordinator = coordinator
            self.languageSelection = languageSelection
            self.automaticLanguageCandidates = automaticLanguageCandidates
            self.retryConfirmation = retryConfirmation
            self.batchSummaryContext = batchSummaryContext
        }
    }

    func performBatchTranscriptionConfirmation(_ execution: BatchTranscriptionConfirmationExecution) async {
        do {
            let context = execution.batchSummaryContext
            let saved = try await context.map { BatchTranscriptionPersistenceStore(database: $0.dbQueue) }?
                .confirmationProcessing(sessionId: execution.confirmation.sessionId)
            if let expectedJobID = execution.confirmation.processingJobID {
                guard saved?.processing?.id == expectedJobID else { throw CancellationError() }
            }
            var capturedProcessing: RecordingProcessing?
            if execution.retryConfirmation.initiallyGeneratesSummary {
                if let savedProcessing = saved?.processing, !execution.confirmation.isRetranscription || saved?.isRetranscriptionPending == true {
                    capturedProcessing = savedProcessing
                } else {
                    guard let workspace = context?.workspace else { throw SummaryWorkflowPreparationError.meetingUnavailable }
                    let options = execution.retryConfirmation.summaryGenerationOptions
                    capturedProcessing = RecordingProcessing(
                        id: .v7(), automatic: true, liveDraft: false,
                        localeIdentifier: execution.confirmation.suggestedLocaleIdentifier,
                        method: .transcript, options: options,
                        generationSettings: SummaryGenerationSettings.current(self.settings, workspace: workspace).applying(options: options),
                        workspaceSettings: workspace.generationSettings,
                        summaryMode: .local, stage: .transcribing
                    )
                }
            }
            try configureConfirmedSummary(execution, processing: &capturedProcessing)
            let onConfirmed: @Sendable (BatchTranscriptionConfirmationService.Result) async -> Void = { [weak self] result in
                await self?.registerConfirmedBatchSummarySessions(
                    anchorSessionID: execution.confirmation.sessionId,
                    result: result
                )
            }
            switch execution.confirmation.purpose {
            case .initialOrRetry:
                if let processing = capturedProcessing, let context {
                    let pipeline = postRecordingPipeline ?? makePostRecordingPipeline(dbQueue: context.dbQueue, coordinator: execution.coordinator)
                    postRecordingPipeline = pipeline
                    try await pipeline.confirmTranscription(
                        sessionID: execution.confirmation.sessionId, processing: processing,
                        expectedProcessingJobID: execution.confirmation.processingJobID ?? saved?.processing?.id,
                        languageSelection: execution.languageSelection,
                        automaticLanguageCandidates: execution.automaticLanguageCandidates
                    ) { recovery in
                        await onConfirmed(.init(meetingId: recovery.session.meetingId, sessionIds: recovery.sessionIDs))
                    }
                } else {
                    try await execution.coordinator.confirmAndEnqueue(
                        sessionId: execution.confirmation.sessionId,
                        processing: capturedProcessing,
                        expectedProcessingJobID: execution.confirmation.processingJobID ?? saved?.processing?.id,
                        languageSelection: execution.languageSelection,
                        automaticLanguageCandidates: execution.automaticLanguageCandidates,
                        onConfirmed: onConfirmed
                    )
                }
            case let .retranscription(sessionIds):
                try await execution.coordinator.confirmRetranscriptionAndEnqueue(
                    sessionIds: sessionIds,
                    processing: capturedProcessing,
                    processingSessionID: execution.confirmation.sessionId,
                    languageSelection: execution.languageSelection,
                    automaticLanguageCandidates: execution.automaticLanguageCandidates,
                    onConfirmed: onConfirmed
                )
            }
        } catch {
            await restoreBatchTranscriptionConfirmation(execution, error: error)
        }
    }

    private func configureConfirmedSummary(
        _ execution: BatchTranscriptionConfirmationExecution, processing capturedProcessing: inout RecordingProcessing?
    ) throws {
        if let context = execution.batchSummaryContext, var processing = capturedProcessing {
            guard processing.method == .transcript else { throw CocoaError(.featureUnsupported) }
            if processing.stage == .recorded {
                processing.options = execution.retryConfirmation.summaryGenerationOptions
                processing.generationSettings = processing.generationSettings.applying(options: processing.options)
            }
            capturedProcessing = processing
            removePendingBatchSummaryFlow(for: execution.confirmation.sessionId, removesJobFromDisplay: true)
            let job = SummaryGenerationJob(
                id: processing.id,
                meetingId: execution.confirmation.meetingId,
                meetingName: context.meetingName,
                includesTranscription: true
            )
            job.recordingSessionID = execution.confirmation.sessionId
            summaries.configureRecordingProcessingActions(job: job, dbQueue: context.dbQueue, workspaceURL: context.workspaceURL)
            job.configureExports(processing.options.exportOptions)
            summaries.summaryGenerationJobs.append(job)
            summaries.summaryRequests.insert(SummaryRequestQueue.Pending(
                sessionID: execution.confirmation.sessionId, meetingId: execution.confirmation.meetingId,
                options: processing.options, dbQueue: context.dbQueue, workspaceURL: context.workspaceURL,
                jobID: job.id, recordingSessionID: job.recordingSessionID, generationSettings: processing.generationSettings
            ))
        }
    }

    func restoreBatchTranscriptionConfirmation(
        _ execution: BatchTranscriptionConfirmationExecution,
        error: Error
    ) async {
        let confirmation = execution.confirmation
        if let pending = summaries.summaryRequests[confirmation.sessionId],
           let job = summaries.summaryGenerationJobs.first(where: { $0.id == pending.jobID }) {
            await failBatchTranscription(in: job, message: error.localizedDescription, dbQueue: pending.dbQueue)
        }
        if let batchSummaryContext = execution.batchSummaryContext {
            batchSummaryContextsBySessionId[confirmation.sessionId] = batchSummaryContext
        }
        if currentMeetingId == confirmation.meetingId {
            switch confirmation.purpose {
            case .initialOrRetry:
                batchTranscriptionState = .awaitingConfirmation(sessionId: confirmation.sessionId)
            case let .retranscription(sessionIds):
                batchTranscriptionState = nil
                retranscribableBatchSessionIds = sessionIds
            }
        }
        setErrorMessage(error.localizedDescription, meetingId: confirmation.meetingId)
        pendingBatchTranscriptionConfirmation = execution.retryConfirmation
        openMainWindow()
    }

    func updatePendingBatchSummaryRequest(
        sessionID: UUID,
        meetingID: UUID,
        options: SummaryGenerationOptions?
    ) {
        removePendingBatchSummaryFlow(for: sessionID, removesJobFromDisplay: true)
        guard let options,
              let context = batchSummaryContextsBySessionId[sessionID] else {
            return
        }

        let job = makeBatchSummaryGenerationJob(
            meetingID: meetingID,
            options: options,
            meetingName: context.meetingName
        )
        summaries.summaryRequests.insert(SummaryRequestQueue.Pending(
            sessionID: sessionID,
            meetingId: meetingID,
            options: options,
            dbQueue: context.dbQueue,
            workspaceURL: context.workspaceURL,
            jobID: job.id, recordingSessionID: job.recordingSessionID,
            generationSettings: SummaryGenerationSettings.current(self.settings, workspace: context.workspace).applying(options: options)
        ))
        summaries.summaryGenerationJobs.append(job)
    }

    func removePendingBatchSummaryFlow(for sessionID: UUID, removesJobFromDisplay: Bool) {
        guard let request = summaries.summaryRequests[sessionID] else { return }
        summaries.removeSessionAliases(for: request)
        if removesJobFromDisplay {
            summaries.summaryGenerationJobs.removeAll { $0.id == request.jobID }
        }
    }

    func registerConfirmedBatchSummarySessions(
        anchorSessionID: UUID,
        result: BatchTranscriptionConfirmationService.Result
    ) {
        guard let request = summaries.summaryRequests.registerSessions(
            anchorSessionID: anchorSessionID, meetingID: result.meetingId, sessionIDs: Set(result.sessionIds)
        ) else { return }
        updateBatchSummaryJobProgress(request)
    }

    func makeBatchSummaryGenerationJob(
        meetingID: UUID,
        options: SummaryGenerationOptions,
        meetingName: String
    ) -> SummaryGenerationJob {
        let job = SummaryGenerationJob(
            meetingId: meetingID,
            meetingName: meetingName,
            includesTranscription: true
        )
        job.configureExports(options.exportOptions)
        return job
    }

    func failBatchTranscription(in job: SummaryGenerationJob, message: String, dbQueue: any WriteDatabase) async {
        summaries.summaryRequests.markFailed(jobID: job.id)
        try? await summaries.updateRecordingProcessing(job: job, dbQueue: dbQueue, stage: .failed, error: message)
        job.progress.transcription = .failed(message)
        job.progress.transcriptionProgress = nil
        job.progress.summaryGeneration = .skipped
        job.progress.workspaceExport = .skipped
    }

    func discardFailedBatchTranscription() {
        guard case let .failed(sessionId, _) = batchTranscriptionState,
              let meetingId = currentMeetingId,
              let dbQueue = currentDbQueue else { return }
        Task {
            do {

                guard try await BatchTranscriptionDiscardService.discardFailedSessionSafely(
                    id: sessionId,
                    metadata: RecordingAudioMetadataStore(database: dbQueue)
                ) else { return }
                removePendingBatchSummaryFlow(for: sessionId, removesJobFromDisplay: false)
                batchSummaryContextsBySessionId.removeValue(forKey: sessionId)
                try refreshBatchTranscriptionState(meetingId: meetingId, dbQueue: dbQueue)
            } catch {
                setErrorMessage(error.localizedDescription, meetingId: meetingId)
            }
        }
    }

    func cancelFailedBatchRetranscription() {
        switch batchTranscriptionState {
        case .retranscriptionFailed, .interrupted(_, true):
            break
        default:
            return
        }
        guard let meetingId = currentMeetingId,
              let dbQueue = currentDbQueue else { return }
        Task {
            do {
                guard let sessionIds = await Self.pendingBatchRetranscriptionSessionIds(
                    meetingId: meetingId,
                    dbQueue: dbQueue
                ),
                    !sessionIds.isEmpty else { return }
                _ = try await BatchTranscriptionConfirmationService.cancelRetranscription(
                    sessionIds: sessionIds,
                    dbQueue: dbQueue
                )
                for sessionID in sessionIds {
                    removePendingBatchSummaryFlow(for: sessionID, removesJobFromDisplay: true)
                }
                guard currentMeetingId == meetingId else { return }
                batchTranscriptionState = nil
                retranscribableBatchSessionIds = sessionIds
            } catch {
                setErrorMessage(error.localizedDescription, meetingId: meetingId)
            }
        }
    }
}
