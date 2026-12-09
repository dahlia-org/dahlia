import DahliaDomain
import DahliaFoundation
import Foundation

/// Owns persisted post-recording recovery decisions independently of a selected meeting or window.
package actor PostRecordingPipeline {
    package typealias RecoveryAction = PostRecordingRecoveryStore.RecoveryAction
    package typealias Recovery = PostRecordingRecoveryStore.Recovery

    private let persistence: PostRecordingRecoveryStore
    private let batchCoordinator: (any PostRecordingTranscriptionQueue)?
    private let summaryTrigger: (any PostRecordingSummaryTrigger)?
    private let confirmationContext: @Sendable () async throws -> BatchTranscriptionPreferencesContext
    private var recoveringJobIDs: Set<UUID> = []
    private var pendingRecoveries: [UUID: Recovery] = [:]

    package init(
        persistence: PostRecordingRecoveryStore,
        batchCoordinator: (any PostRecordingTranscriptionQueue)? = nil,
        summaryTrigger: (any PostRecordingSummaryTrigger)? = nil,
        confirmationContext: @escaping @Sendable () async throws -> BatchTranscriptionPreferencesContext = { throw CocoaError(.featureUnsupported) }
    ) {
        self.persistence = persistence
        self.batchCoordinator = batchCoordinator
        self.summaryTrigger = summaryTrigger
        self.confirmationContext = confirmationContext
    }

    package func recoverOnLaunch(
        excludingJobIDs: Set<UUID> = [],
        includingDismissedSessionID: UUID? = nil,
        onUnreadable: @Sendable (UUID) async -> Void,
        resume: @escaping @Sendable (Recovery) async throws -> Void = { _ in }
    ) async throws {
        let sessions = try await persistence.recoverableSessions()
        try await resumeRecoverableSessions(
            sessions, excludingJobIDs: excludingJobIDs, includingDismissedSessionID: includingDismissedSessionID,
            onUnreadable: onUnreadable, resume: resume
        )
    }

    package func resumeAfterRecording(
        sessionID: UUID,
        onUnreadable: @Sendable (UUID) async -> Void,
        resume: @escaping @Sendable (Recovery) async throws -> Void = { _ in }
    ) async throws {
        let session = try await persistence.completedSession(sessionID: sessionID)
        try await resumeRecoverableSessions(
            [session], excludingJobIDs: [], includingDismissedSessionID: nil, onUnreadable: onUnreadable, resume: resume
        )
    }

    private func resumeRecoverableSessions(
        _ sessions: [RecordingSessionRecord],
        excludingJobIDs: Set<UUID>,
        includingDismissedSessionID: UUID?,
        onUnreadable: @Sendable (UUID) async -> Void,
        resume: @escaping @Sendable (Recovery) async throws -> Void
    ) async throws {
        var handledJobIDs = excludingJobIDs
        for session in sessions {
            try Task.checkCancellation()
            guard let json = session.processingJSON else { continue }
            guard let processing = try? JSONDecoder().decode(RecordingProcessing.self, from: Data(json.utf8)) else {
                await onUnreadable(session.meetingId)
                continue
            }
            guard isRecoverable(processing, sessionID: session.id, includingDismissedSessionID: includingDismissedSessionID),
                  pendingRecoveries[processing.id] == nil,
                  handledJobIDs.insert(processing.id).inserted,
                  recoveringJobIDs.insert(processing.id).inserted else { continue }
            defer { recoveringJobIDs.remove(processing.id) }

            let ids = processing.sessionIDs.isEmpty ? [session.id] : processing.sessionIDs
            let metadata = try await persistence.summaryContext(meetingID: session.meetingId, sessionIDs: ids)
            let action: RecoveryAction = if processing.stage == .failed || processing.stage == .cancelled {
                .failure
            } else if processing.method != .transcript || Set(ids).isSubset(of: Set(metadata.2)) {
                .summary
            } else if processing.stage == .transcribing {
                .transcription
            } else {
                .confirmation
            }
            let recovery = Recovery(
                session: session, processing: processing, action: action, workspaceURL: metadata.0,
                meetingName: metadata.1, sessionIDs: ids, completedSessionIDs: metadata.2
            )
            if action == .confirmation {
                guard let batchCoordinator else { throw CocoaError(.featureUnsupported) }
                try await confirm(recovery, using: batchCoordinator, resume: resume)
                continue
            }
            if action == .transcription, batchCoordinator == nil { throw CocoaError(.featureUnsupported) }
            try await resume(recovery)
            if action == .summary {
                try await triggerSummary(for: recovery)
            }
            if action == .transcription {
                try await enqueueRecoveredTranscription(recovery)
            }
        }
    }

    private func confirm(
        _ recovery: Recovery,
        using queue: any PostRecordingTranscriptionQueue,
        resume: @escaping @Sendable (Recovery) async throws -> Void
    ) async throws {
        let context = try await confirmationContext()
        let preferences = try await persistence.confirmationPreferences(
            sessionID: recovery.session.id,
            localeIdentifier: recovery.processing.localeIdentifier,
            context: context
        )
        try await confirmTranscription(
            sessionID: recovery.session.id, processing: recovery.processing, expectedProcessingJobID: recovery.processing.id,
            languageSelection: preferences.languageSelection, automaticLanguageCandidates: preferences.automaticLanguageCandidateSnapshot,
            using: queue, resume: resume
        )
    }

    /// Normal confirmation and launch recovery register the same durable continuation before enqueueing.
    package func confirmTranscription(
        sessionID: UUID,
        processing: RecordingProcessing,
        expectedProcessingJobID: UUID?,
        languageSelection: BatchTranscriptionLanguageSelection,
        automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?,
        resume: @escaping @Sendable (Recovery) async throws -> Void = { _ in }
    ) async throws {
        guard let batchCoordinator else { throw CocoaError(.featureUnsupported) }
        guard pendingRecoveries[processing.id] == nil,
              recoveringJobIDs.insert(processing.id).inserted else { throw CancellationError() }
        defer { recoveringJobIDs.remove(processing.id) }
        try await confirmTranscription(
            sessionID: sessionID, processing: processing, expectedProcessingJobID: expectedProcessingJobID,
            languageSelection: languageSelection, automaticLanguageCandidates: automaticLanguageCandidates,
            using: batchCoordinator, resume: resume
        )
    }

    private func confirmTranscription(
        sessionID: UUID,
        processing: RecordingProcessing,
        expectedProcessingJobID: UUID?,
        languageSelection: BatchTranscriptionLanguageSelection,
        automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?,
        using queue: any PostRecordingTranscriptionQueue,
        resume: @escaping @Sendable (Recovery) async throws -> Void
    ) async throws {
        guard processing.method == .transcript else { throw CocoaError(.featureUnsupported) }
        var confirmedProcessing = processing
        confirmedProcessing.stage = .transcribing
        confirmedProcessing.error = nil
        let savedProcessing = confirmedProcessing
        try await queue.confirmAndEnqueue(
            sessionId: sessionID, processing: savedProcessing, expectedProcessingJobID: expectedProcessingJobID,
            languageSelection: languageSelection, automaticLanguageCandidates: automaticLanguageCandidates
        ) { result in
            try await self.registerConfirmedTranscription(sessionID: sessionID, processing: savedProcessing, result: result, resume: resume)
        }
    }

    private func registerConfirmedTranscription(
        sessionID: UUID,
        processing: RecordingProcessing,
        result: BatchTranscriptionConfirmationService.Result,
        resume: @Sendable (Recovery) async throws -> Void
    ) async throws {
        let recovery = try await persistence.confirmedRecovery(sessionID: sessionID, processingID: processing.id, result: result)
        pendingRecoveries[recovery.processing.id] = recovery
        do {
            try await resume(recovery)
            guard try await canContinue(recovery) else { throw CancellationError() }
        } catch {
            pendingRecoveries[recovery.processing.id] = nil
            throw error
        }
    }

    package func handleBatchUpdate(_ update: BatchTranscriptionUpdate) async throws {
        let message: String
        switch update.state {
        case .completed:
            try await transcriptionCompleted(sessionID: update.state.sessionId)
            return
        case let .failed(_, error), let .retranscriptionFailed(_, error):
            message = error
        case .interrupted:
            message = L10n.batchTranscriptionInterrupted
        default:
            return
        }
        for recovery in Array(pendingRecoveries.values) where recovery.sessionIDs.contains(update.state.sessionId) {
            try await self.update(sessionID: recovery.session.id, expectedJobID: recovery.processing.id, stage: .failed, error: message)
        }
    }

    /// SQLite completion markers, rather than UI progress, decide when the entire input is ready.
    package func transcriptionCompleted(sessionID: UUID) async throws {
        for recovery in Array(pendingRecoveries.values) where recovery.sessionIDs.contains(sessionID) {
            let ready = try await persistence.isReady(sessionIDs: recovery.sessionIDs)
            guard ready, pendingRecoveries.removeValue(forKey: recovery.processing.id) != nil else { continue }
            do {
                try await triggerSummary(for: recovery)
            } catch {
                try await update(
                    sessionID: recovery.session.id,
                    expectedJobID: recovery.processing.id,
                    stage: .failed,
                    error: error.localizedDescription
                )
                throw error
            }
        }
    }

    private func triggerSummary(for recovery: Recovery) async throws {
        guard let summaryTrigger, try await canContinue(recovery) else { return }
        try await summaryTrigger.triggerSummary(PostRecordingSummaryRequest(
            jobID: recovery.processing.id, sessionID: recovery.session.id, meetingID: recovery.session.meetingId,
            workspaceURL: recovery.workspaceURL, options: recovery.processing.options, generationSettings: recovery.processing.generationSettings
        ))
    }

    private func canContinue(_ recovery: Recovery) async throws -> Bool {
        try await persistence.canContinue(recovery: recovery)
    }

    /// Commits cancellation before stopping workers, so delayed results cannot replace durable text.
    package func cancel(sessionID: UUID, expectedJobID: UUID) async throws -> Bool {
        let processing = try await persistence.cancel(sessionID: sessionID, expectedJobID: expectedJobID)
        pendingRecoveries[expectedJobID] = nil
        if processing.transcriptionOnly != true {
            for id in processing.sessionIDs.isEmpty ? [sessionID] : processing.sessionIDs {
                await batchCoordinator?.cancel(sessionId: id)
            }
        }
        return processing.transcriptionOnly == true
    }

    package func dismissFailure(sessionID: UUID, expectedJobID: UUID) async throws {
        try await persistence.dismissFailure(sessionID: sessionID, expectedJobID: expectedJobID)
    }

    package func retry(
        sessionID: UUID,
        expectedJobID: UUID,
        generationSettings: SummaryGenerationSettings
    ) async throws {
        try await persistence.retry(sessionID: sessionID, expectedJobID: expectedJobID, generationSettings: generationSettings)
        pendingRecoveries[expectedJobID] = nil
    }

    package func update(
        sessionID: UUID,
        expectedJobID: UUID,
        stage: RecordingProcessing.Stage,
        error: String? = nil
    ) async throws {
        try await persistence.update(
            sessionID: sessionID, expectedJobID: expectedJobID, stage: stage, error: error
        )
        if stage == .failed || stage == .cancelled || stage == .succeeded { pendingRecoveries[expectedJobID] = nil }
    }

    private func isRecoverable(_ processing: RecordingProcessing, sessionID: UUID, includingDismissedSessionID: UUID?) -> Bool {
        (!((processing.stage == .failed || processing.stage == .cancelled) && processing.failureDismissed == true)
            || sessionID == includingDismissedSessionID) &&
            processing.stage != .succeeded && (processing.automatic || processing.stage != .recorded)
    }

    private func enqueueRecoveredTranscription(_ recovery: Recovery) async throws {
        guard try await canContinue(recovery) else { return }
        pendingRecoveries[recovery.processing.id] = recovery
        for id in recovery.sessionIDs where !recovery.completedSessionIDs.contains(id) {
            guard try await canContinue(recovery) else { break }
            await batchCoordinator?.enqueue(sessionId: id)
        }
    }

}
