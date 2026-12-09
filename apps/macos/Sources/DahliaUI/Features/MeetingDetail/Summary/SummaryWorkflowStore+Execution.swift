import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation
import SwiftUI

package extension SummaryWorkflowStore {
    @discardableResult
    func startSummaryGeneration(
        _ request: SummaryGenerationRequest,
        job existingJob: SummaryGenerationJob? = nil
    ) -> Bool {
        if isSummaryGenerating(meetingId: request.meetingId) {
            guard let job = existingJob else { return false }
            let sessionID = job.recordingSessionID ?? job.id
            let pending = PendingBatchSummaryRequest(
                sessionID: sessionID, meetingId: request.meetingId,
                options: request.options, dbQueue: request.dbQueue, workspaceURL: request.workspaceURL,
                jobID: job.id, recordingSessionID: job.recordingSessionID, generationSettings: request.generationSettings
            )
            summaryRequests.insert(pending, completedSessionIDs: [sessionID], allowsCoalescing: false)
            return true
        }
        let job = existingJob ?? SummaryGenerationJob(meetingId: request.meetingId, meetingName: request.meetingName)
        job.configureExports(request.options.exportOptions)
        if existingJob == nil {
            summaryGenerationJobs.append(job)
        }
        if job.transcriptionOnly {
            if let sessionID = job.recordingSessionID { recordBatchTranscriptionTelemetry(.queued(sessionId: sessionID)) }
        } else {
            summaryErrorsByMeetingId.removeValue(forKey: request.meetingId)
            summaryRequests.markStarted(meetingID: request.meetingId, jobID: job.id)
            summaryGeneratingMeetingIDs = summaryRequests.activeMeetingIDs
            if currentMeetingId == request.meetingId { lastSummaryURL = nil }
            usageTelemetryReporter(.summary(.started, trigger: request.telemetryTrigger))
        }

        job.task = Task { [weak self] in
            await self?.runSummaryGeneration(request, job: job)
        }
        return true
    }

    func runSummaryGeneration(_ request: SummaryGenerationRequest, job: SummaryGenerationJob) async {
        let preparedRequest: SummaryGenerationRequest
        do {
            preparedRequest = try await request.resolvingWorkspaceSettings(preferences: settings.preferences.access)
        } catch {
            await failSummaryGeneration(error.localizedDescription, dbQueue: request.dbQueue, job: job)
            finishSummaryGeneration(request, job: job)
            return
        }
        defer { finishSummaryGeneration(request, job: job) }

        if request.retriesFailedPersistence {
            if let message = await recoverFailedPersistenceForSummary() {
                await failSummaryGeneration(message, dbQueue: request.dbQueue, job: job)
                return
            }
        }

        do {
            try await runSummaryWorkflow(preparedRequest, job: job)
        } catch {
            await failSummaryGeneration(
                error.localizedDescription, dbQueue: request.dbQueue, job: job,
                stage: error is CancellationError ? .cancelled : .failed
            )
            if job.transcriptionOnly { job.progress.summaryGeneration = .skipped }
            if Self.shouldCaptureSummaryGenerationError(error) {
                FeatureErrorReporter.capture(error, context: ["source": job.transcriptionOnly ? "batchTranscription" : "summaryGeneration"])
            }
        }
    }

    func configureRecordingProcessingActions(job: SummaryGenerationJob, dbQueue: any WriteDatabase, workspaceURL _: URL?) {
        guard let sessionID = job.recordingSessionID else { return }
        let jobID = job.id
        let pipeline = postRecordingPipeline ?? PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: dbQueue))
        job.persistFailureDismissal = {
            try await pipeline.dismissFailure(sessionID: sessionID, expectedJobID: jobID)
        }
        job.cancel = { [weak self, weak job] in
            guard let self, let job else { return }
            Task {
                do {
                    let transcriptionOnly = try await pipeline.cancel(sessionID: sessionID, expectedJobID: jobID)
                    job.task?.cancel()
                    if transcriptionOnly { self.cancelBatchTelemetry(sessionID) }
                    job.progress.transcription = .skipped
                    job.progress.summaryGeneration = .skipped
                    job.progress.workspaceExport = .skipped
                    self.removePendingBatchSummaryFlow(sessionID, false)
                    job.isCancelled = true
                    self.summaryRequests.markFinished(meetingID: job.meetingId, jobID: job.id)
                    self.summaryGeneratingMeetingIDs = self.summaryRequests.activeMeetingIDs
                    await self.summaryWorkflow.cancel(jobID: job.id)
                } catch { self.setErrorMessage(error.localizedDescription, meetingId: job.meetingId) }
            }
        }
        job.retry = { [weak self, weak job] in
            guard let self, let job else { return }
            Task {
                do {
                    await job.task?.value
                    guard let processing = try await RecordingProcessingStore(database: dbQueue).load(sessionId: sessionID),
                          processing.id == job.id else { return }
                    guard let workspace = try await MeetingReadStore(database: dbQueue).workspace(meetingId: job.meetingId)
                    else { throw SummaryGenerationPreparationError.meetingUnavailable }
                    let settings = SummaryGenerationSettings.current(self.settings, workspace: workspace).applying(options: processing.options)
                    try await pipeline.retry(sessionID: sessionID, expectedJobID: job.id, generationSettings: settings)
                    self.summaryGenerationJobs.removeAll { $0.id == job.id }
                    try await self.restoreRecordingProcessing(dbQueue)
                } catch { self.setErrorMessage(error.localizedDescription, meetingId: job.meetingId) }
            }
        }
    }

    func updateRecordingProcessing(
        job: SummaryGenerationJob, dbQueue: any WriteDatabase, stage: RecordingProcessing.Stage, error: String? = nil
    ) async throws {
        guard let sessionID = job.recordingSessionID else { return }
        let pipeline = postRecordingPipeline ?? PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: dbQueue))
        try await pipeline.update(sessionID: sessionID, expectedJobID: job.id, stage: stage, error: error)
    }

    func runSummaryWorkflow(_ request: SummaryGenerationRequest, job: SummaryGenerationJob) async throws {
        // One execution emits at most seven stage events; UI consumption never gates durable writes.
        let (events, continuation) = AsyncStream.makeStream(of: SummaryWorkflowEngine.Event.self, bufferingPolicy: .bufferingNewest(8))
        let projection = Task { [weak self] in
            for await event in events {
                self?.applySummaryWorkflowEvent(event, request: request, job: job)
            }
        }
        do {
            let workflow = summaryWorkflow
            let submission = try await workflow.submit(
                request: request, sessionID: job.recordingSessionID, jobID: job.id,
                onEvent: { continuation.yield($0) }, onFinish: { continuation.finish() }
            )
            if !submission.accepted { continuation.finish() }
            try await withTaskCancellationHandler {
                try await submission.execution.value
            } onCancel: {
                Task { await workflow.cancel(jobID: job.id) }
            }
            continuation.finish()
            await projection.value
        } catch {
            continuation.finish()
            await projection.value
            throw error
        }
    }

    func applySummaryWorkflowEvent(_ event: SummaryWorkflowEngine.Event, request: SummaryGenerationRequest, job: SummaryGenerationJob) {
        guard !job.isCancelled, !isSummaryWorkflowStopping else { return }
        switch event {
        case .generating:
            job.progress.summaryGeneration = .running
            job.showStage("summarizing")
        case .saving:
            job.showStage("saving")
        case let .saved(document):
            job.progress.summaryGeneration = .completed
            if currentMeetingId == request.meetingId {
                summaryReloadTask?.cancel()
                summaryReloadTask = nil
                summaryProjectionGeneration &+= 1
                currentSummaryDocument = document
                currentSummaryGoogleFileId = nil
            }
        case .exporting:
            usageTelemetryReporter(.export(.started, destination: .workspace, trigger: .summaryGeneration))
            job.progress.workspaceExport = .running
        case let .exported(url):
            job.progress.workspaceExport = .completed
            usageTelemetryReporter(.export(.completed, destination: .workspace, trigger: .summaryGeneration))
            if currentMeetingId == request.meetingId { lastSummaryURL = url }
        case let .exportFailed(error):
            job.progress.workspaceExport = .failed(error.localizedDescription)
            summaryErrorsByMeetingId[request.meetingId] = error.localizedDescription
            FeatureErrorReporter.capture(error, context: ["source": "workspaceSummaryExport"])
            usageTelemetryReporter(.export(.failed(.export), destination: .workspace, trigger: .summaryGeneration))
        case .exportSkipped:
            job.progress.workspaceExport = .skipped
        }
    }

    func failSummaryGeneration(
        _ message: String,
        dbQueue: any WriteDatabase,
        job: SummaryGenerationJob,
        stage: RecordingProcessing.Stage = .failed,
        persistsFailure: Bool = true
    ) async {
        guard !job.isCancelled, !isSummaryWorkflowStopping else { return }
        summaryRequests.markFailed(jobID: job.id)
        if persistsFailure { try? await updateRecordingProcessing(job: job, dbQueue: dbQueue, stage: stage, error: message) }
        if job.transcriptionOnly {
            if !job.isCancelled { job.progress.transcription = .failed(message) }
            job.progress.summaryGeneration = .skipped
        } else {
            if !job.progress.transcription.isTerminal { job.progress.transcription = .failed(message) }
            summaryErrorsByMeetingId[job.meetingId] = message
            if currentMeetingId == job.meetingId { requestShowSummaryTab = false }
            job.progress.summaryGeneration = .failed(message)
        }
        job.progress.workspaceExport = .skipped
    }

    func finishSummaryGeneration(
        _ request: SummaryGenerationRequest,
        job: SummaryGenerationJob
    ) {
        job.cancel = nil
        job.task = nil
        guard !isSummaryWorkflowStopping else { return }
        if !job.hasFailure { job.stageLabel = nil }
        if job.transcriptionOnly {
            if let sessionID = job.recordingSessionID {
                if job.hasFailure {
                    recordBatchTranscriptionTelemetry(.retranscriptionFailed(sessionId: sessionID, message: ""))
                } else if !job.isCancelled {
                    recordBatchTranscriptionTelemetry(.completed(sessionId: sessionID))
                }
            }
        } else {
            summaryRequests.markFinished(meetingID: request.meetingId, jobID: job.id)
            summaryGeneratingMeetingIDs = summaryRequests.activeMeetingIDs
            if job.hasFailure {
                usageTelemetryReporter(.summary(.failed(.generation), trigger: request.telemetryTrigger))
            } else {
                usageTelemetryReporter(.summary(.completed, trigger: request.telemetryTrigger))
            }
        }
        if !job.hasFailure, !job.isCancelled, job.progress.isAllDone {
            Task { [weak self] in
                guard let self else { return }
                try? await self.summaryJobSleeper(.seconds(2))
                withAnimation(.easeOut(duration: 0.3)) {
                    self.summaryGenerationJobs.removeAll { $0.id == job.id }
                }
            }
        }

        if !job.transcriptionOnly {
            generatePendingBatchSummaryIfReady(
                meetingId: request.meetingId,
                precedingAutomaticRequest: request.telemetryTrigger == .automaticAfterBatch ? request : nil
            )
        }
    }

    nonisolated static func shouldCaptureSummaryGenerationError(_ error: any Error) -> Bool {
        if error is CancellationError { return false }
        if let configurationError = error as? AIConfigurationError, case .accountNotReady = configurationError { return false }
        guard let error = error as? PiRuntimeError else { return true }
        return switch error {
        case .helperNotBundled, .piCommandNotFound, .notLoggedIn, .providerSignInRequired, .providerAuthenticationFailed, .requestTimedOut,
             .turnInterrupted:
            false
        default:
            true
        }
    }

    func registerRecoveredSummary(_ job: SummaryGenerationJob) {
        summaryGenerationJobs.append(job)
        summaryRequests.markStarted(meetingID: job.meetingId, jobID: job.id)
        summaryGeneratingMeetingIDs = summaryRequests.activeMeetingIDs
    }

    func observeRecoveredSummary(
        _ request: SummaryGenerationRequest,
        jobID: UUID,
        execution: Task<Void, any Error>,
        events: AsyncStream<SummaryWorkflowEngine.Event>
    ) {
        guard !isSummaryWorkflowStopping,
              let job = summaryGenerationJobs.first(where: { $0.id == jobID }), !job.isCancelled else { return }
        summaryRequests.remove(jobID: job.id)
        job.configureExports(request.options.exportOptions)
        summaryErrorsByMeetingId.removeValue(forKey: request.meetingId)
        summaryRequests.markStarted(meetingID: request.meetingId, jobID: job.id)
        summaryGeneratingMeetingIDs = summaryRequests.activeMeetingIDs
        if currentMeetingId == request.meetingId { lastSummaryURL = nil }
        usageTelemetryReporter(.summary(.started, trigger: request.telemetryTrigger))
        let projection = Task { [weak self] in
            for await event in events {
                self?.applySummaryWorkflowEvent(event, request: request, job: job)
            }
            if case let .failure(error) = await execution.result {
                await self?.failSummaryGeneration(
                    error.localizedDescription, dbQueue: request.dbQueue, job: job,
                    stage: error is CancellationError ? .cancelled : .failed, persistsFailure: false
                )
            }
            self?.finishSummaryGeneration(request, job: job)
        }
        job.task = projection
    }

}
