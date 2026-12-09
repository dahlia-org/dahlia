import DahliaAI
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation

@MainActor
@Observable
package final class BatchTranscriptionStore {
    package struct Context {
        package var currentMeetingId: UUID?
        package var currentDbQueue: (any WriteDatabase)?
        package var currentWorkspaceURL: URL?
        package var transcriptionLocale = ""
        package var supportedLocales: [Locale] = []
        package var isListening = false
        package var isBatchRecording = false
        package var recordingMeetingId: UUID?

        package init(
            currentMeetingId: UUID? = nil,
            currentDbQueue: (any WriteDatabase)? = nil,
            currentWorkspaceURL: URL? = nil,
            transcriptionLocale: String = "",
            supportedLocales: [Locale] = [],
            isListening: Bool = false,
            isBatchRecording: Bool = false,
            recordingMeetingId: UUID? = nil
        ) {
            self.currentMeetingId = currentMeetingId
            self.currentDbQueue = currentDbQueue
            self.currentWorkspaceURL = currentWorkspaceURL
            self.transcriptionLocale = transcriptionLocale
            self.supportedLocales = supportedLocales
            self.isListening = isListening
            self.isBatchRecording = isBatchRecording
            self.recordingMeetingId = recordingMeetingId
        }
    }

    package struct Actions {
        package var reportError: @MainActor (String?, UUID?) -> Void
        package var reloadMeeting: @MainActor (UUID) async -> Void
        package var setProject: @MainActor (URL?, UUID?, String?) -> Void
        package var openMainWindow: @MainActor () -> Void

        package init(
            reportError: @escaping @MainActor (String?, UUID?) -> Void,
            reloadMeeting: @escaping @MainActor (UUID) async -> Void,
            setProject: @escaping @MainActor (URL?, UUID?, String?) -> Void,
            openMainWindow: @escaping @MainActor () -> Void
        ) {
            self.reportError = reportError
            self.reloadMeeting = reloadMeeting
            self.setProject = setProject
            self.openMainWindow = openMainWindow
        }
    }

    package let context: @MainActor () -> Context
    package let actions: Actions
    package let settings: AppSettings
    package let summaryWorkflow: SummaryWorkflowCoordinator
    package let summaries: SummaryWorkflowStore
    package let usageTelemetryReporter: UsageTelemetryReporter

    package init(
        settings: AppSettings,
        summaryWorkflow: SummaryWorkflowCoordinator,
        summaries: SummaryWorkflowStore,
        telemetry: @escaping UsageTelemetryReporter,
        context: @escaping @MainActor () -> Context,
        actions: Actions
    ) {
        self.settings = settings
        self.summaryWorkflow = summaryWorkflow
        self.summaries = summaries
        self.usageTelemetryReporter = telemetry
        self.context = context
        self.actions = actions
    }

    package var currentMeetingId: UUID? { context().currentMeetingId }
    package var currentDbQueue: (any WriteDatabase)? { context().currentDbQueue }
    package var currentWorkspaceURL: URL? { context().currentWorkspaceURL }
    package var transcriptionLocale: String { context().transcriptionLocale }
    package var supportedLocales: [Locale] { context().supportedLocales }
    package var isListening: Bool { context().isListening }
    package var isBatchRecording: Bool { context().isBatchRecording }
    package var recordingMeetingId: UUID? { context().recordingMeetingId }

    package func setErrorMessage(_ message: String?, meetingId: UUID?) { actions.reportError(message, meetingId) }
    package func openMainWindow() { actions.openMainWindow() }

    package var batchTranscriptionState: BatchTranscriptionState?

    package var batchTranscriptionRecoveryAlert: BatchTranscriptionRecoveryAlert?

    package var offscreenBatchTranscriptionChangeToken: UInt64 = 0

    package var retranscribableBatchSessionIds: [UUID] = []

    package var pendingBatchTranscriptionConfirmation: BatchTranscriptionConfirmation?

    package var recordingProcessingDatabaseQueue: (any WriteDatabase)?

    package var batchSummaryContextsBySessionId: [UUID: BatchSummaryContext] = [:]

    package var canRetranscribeBatchAudio: Bool {
        guard !retranscribableBatchSessionIds.isEmpty, !isListening else { return false }
        return switch batchTranscriptionState {
        case nil, .failed, .retranscriptionFailed, .interrupted:
            true
        default:
            false
        }
    }

    package var canStartOrResumeBatchTranscription: Bool {
        guard !isListening else { return false }
        return switch batchTranscriptionState {
        case .awaitingConfirmation:
            true
        case .failed, .interrupted(_, false):
            !retranscribableBatchSessionIds.isEmpty
        case .retranscriptionFailed, .interrupted(_, true):
            !retranscribableBatchSessionIds.isEmpty
        default:
            false
        }
    }

    package var batchTranscriptionActionTitle: String {
        switch batchTranscriptionState {
        case .awaitingConfirmation:
            L10n.reviewBatchTranscription
        case .interrupted:
            L10n.resumeBatchTranscription
        case .failed, .retranscriptionFailed:
            L10n.retryBatchTranscription
        default:
            L10n.transcribe
        }
    }

    package var batchTranscriptionFailureMessage: String? {
        switch batchTranscriptionState {
        case let .failed(_, message), let .retranscriptionFailed(_, message):
            message
        default:
            nil
        }
    }

    package var isBatchRetranscriptionFailure: Bool {
        if case .retranscriptionFailed = batchTranscriptionState { true } else { false }
    }

    package var batchTranscriptionCoordinator: BatchTranscriptionCoordinator?

    package var postRecordingPipeline: PostRecordingPipeline?

    package var batchTranscriptionRecoveryTask: Task<Void, Never>?

    package var activeBatchTelemetrySessionIDs: Set<UUID> = []

    package var onBatchTranscriptionRecoveryCompleted: (@MainActor @Sendable () async -> Void)?

    package var audioRetentionOperationTask: Task<Void, Never>?

    package func configureBatchTranscription(
        dbQueue: any WriteDatabase,
        managedRootURL: URL = BatchAudioStorage.managedRootURL,
        recoverExistingSessions: Bool = true,
        onRecoveryCompleted: (@MainActor @Sendable () async -> Void)? = nil
    ) {
        guard batchTranscriptionCoordinator == nil else { return }
        let settings = self.settings
        let coordinator = BatchTranscriptionCoordinator(
            persistence: BatchTranscriptionPersistenceStore(database: dbQueue),
            reportError: { FeatureErrorReporter.capture($0, context: $1) },
            managedRootURL: managedRootURL,
            speechRecognizer: AppleBatchSpeechRecognizer(stallTimeoutProvider: {
                await MainActor.run { settings.batchTranscriptionStallTimeout }
            }),
            audioRetentionPeriod: settings.batchAudioRetentionPeriod
        ) { [weak self] update in
            await self?.handleBatchTranscriptionUpdate(update)
        }
        batchTranscriptionCoordinator = coordinator
        postRecordingPipeline = makePostRecordingPipeline(dbQueue: dbQueue, coordinator: coordinator)
        recordingProcessingDatabaseQueue = dbQueue
        onBatchTranscriptionRecoveryCompleted = onRecoveryCompleted
        guard recoverExistingSessions else { return }
        retryBatchTranscriptionRecovery()
    }

    package func makePostRecordingPipeline(
        dbQueue: any WriteDatabase,
        coordinator: BatchTranscriptionCoordinator?
    ) -> PostRecordingPipeline {
        PostRecordingPipeline(
            persistence: PostRecordingRecoveryStore(database: dbQueue), batchCoordinator: coordinator,
            summaryTrigger: PostRecordingSummaryExecutor(
                database: dbQueue,
                workflow: summaryWorkflow,
                observe: { [weak self] request, jobID, execution, events in
                    Task { await self?.summaries.observeRecoveredSummary(request, jobID: jobID, execution: execution, events: events) }
                }
            ),
            confirmationContext: { [weak self] in
                guard let self else { throw CancellationError() }
                return await self.batchTranscriptionPreferencesContext()
            }
        )
    }

    package func restoreRecordingProcessing(dbQueue: any WriteDatabase, includingDismissedSessionID: UUID? = nil) async throws {
        let pipeline = postRecordingPipeline ?? makePostRecordingPipeline(dbQueue: dbQueue, coordinator: batchTranscriptionCoordinator)
        try await pipeline.recoverOnLaunch(
            excludingJobIDs: Set(summaries.summaryGenerationJobs.map(\.id)),
            includingDismissedSessionID: includingDismissedSessionID,
            onUnreadable: { [weak self] meetingID in
                await self?.setErrorMessage(L10n.processingDataUnreadable, meetingId: meetingID)
            },
            resume: { [weak self] recovery in
                guard let self else { throw CancellationError() }
                try await self.resumeRecoveredProcessing(recovery, dbQueue: dbQueue)
            }
        )
    }

    package func resumeRecoveredProcessing(_ recovery: PostRecordingPipeline.Recovery, dbQueue: any WriteDatabase) async throws {
        let session = recovery.session
        let processing = recovery.processing
        let workspaceURL = recovery.workspaceURL
        let ids = recovery.sessionIDs
        let finished = recovery.completedSessionIDs
        if recovery.action == .failure {
            let meetingName = recovery.meetingName
            let job = SummaryGenerationJob(
                id: processing.id,
                meetingId: session.meetingId,
                meetingName: meetingName,
                includesTranscription: processing.transcriptionOnly == true,
                transcriptionOnly: processing.transcriptionOnly == true
            )
            job.recordingSessionID = session.id
            job.isCancelled = processing.stage == .cancelled
            if processing.transcriptionOnly == true {
                job.progress.transcription = job.isCancelled ? .skipped : .failed(processing.error ?? L10n.recordingProcessingFailed)
                job.progress.summaryGeneration = .skipped
            } else {
                job.progress.summaryGeneration = job.isCancelled ? .skipped : .failed(processing.error ?? L10n.recordingProcessingFailed)
            }
            job.progress.workspaceExport = .skipped
            if let stage = processing.failedStage { job.showStage(stage.rawValue) }
            summaries.configureRecordingProcessingActions(job: job, dbQueue: dbQueue, workspaceURL: workspaceURL)
            summaries.summaryGenerationJobs.append(job)
        } else if recovery.action == .summary {
            let job = SummaryGenerationJob(
                id: processing.id,
                meetingId: session.meetingId,
                meetingName: recovery.meetingName,
                includesTranscription: processing.transcriptionOnly == true,
                transcriptionOnly: processing.transcriptionOnly == true
            )
            job.recordingSessionID = session.id
            summaries.configureRecordingProcessingActions(job: job, dbQueue: dbQueue, workspaceURL: workspaceURL)
            summaries.registerRecoveredSummary(job)
        } else if recovery.action == .transcription {
            let job = SummaryGenerationJob(
                id: processing.id,
                meetingId: session.meetingId,
                meetingName: recovery.meetingName,
                includesTranscription: true
            )
            job.recordingSessionID = session.id
            summaries.configureRecordingProcessingActions(job: job, dbQueue: dbQueue, workspaceURL: workspaceURL)
            job.configureExports(processing.options.exportOptions)
            let pending = SummaryRequestQueue.Pending(
                sessionID: session.id,
                meetingId: session.meetingId,
                options: processing.options,
                dbQueue: dbQueue,
                workspaceURL: workspaceURL,
                jobID: job.id, recordingSessionID: job.recordingSessionID,
                generationSettings: processing.generationSettings
            )
            summaries.summaryRequests.insert(pending, sessionIDs: Set(ids), completedSessionIDs: Set(finished))
            summaries.summaryGenerationJobs.append(job)
        } else {
            throw CocoaError(.featureUnsupported)
        }
    }

    package func enqueueAudioRetentionOperation(
        _ operation: @escaping @Sendable (BatchTranscriptionCoordinator) async -> Void
    ) {
        guard let coordinator = batchTranscriptionCoordinator else { return }
        let precedingTask = audioRetentionOperationTask
        audioRetentionOperationTask = Task {
            await precedingTask?.value
            await operation(coordinator)
        }
    }

}
