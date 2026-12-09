import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation

package extension BatchTranscriptionStore {
    func finishStoppedBatchRecording(
        recordingSessionId: UUID,
        stopResult: RecordingSessionController.StopResult?,
        persistenceResult: MeetingPersistenceStopResult,
        meetingId: UUID?,
        workspaceURL: URL?,
        dbQueue: (any WriteDatabase)?
    ) async {
        if let failureMessage = Self.stoppedBatchRecordingFailureMessage(
            stopResult: stopResult,
            persistenceResult: persistenceResult
        ) {
            if currentMeetingId == meetingId {
                batchTranscriptionState = .failed(
                    sessionId: recordingSessionId,
                    message: failureMessage
                )
            }
        } else if let meetingId {
            if currentMeetingId == meetingId {
                batchTranscriptionState = .awaitingConfirmation(sessionId: recordingSessionId)
            }
            do {
                let processing: RecordingProcessing? = if let dbQueue {
                    try await RecordingProcessingStore(database: dbQueue).load(sessionId: recordingSessionId)
                } else { nil }
                if processing?.automatic == true, let dbQueue {
                    let pipeline = postRecordingPipeline ?? makePostRecordingPipeline(dbQueue: dbQueue, coordinator: batchTranscriptionCoordinator)
                    postRecordingPipeline = pipeline
                    try await pipeline.resumeAfterRecording(
                        sessionID: recordingSessionId,
                        onUnreadable: { [weak self] meetingID in
                            await self?.setErrorMessage(L10n.processingDataUnreadable, meetingId: meetingID)
                        },
                        resume: { [weak self] recovery in
                            guard let self else { throw CancellationError() }
                            try await self.resumeRecoveredProcessing(recovery, dbQueue: dbQueue)
                        }
                    )
                    return
                }
                presentBatchTranscriptionConfirmation(
                    sessionId: recordingSessionId,
                    meetingId: meetingId,
                    suggestedLocaleIdentifier: processing?.localeIdentifier ?? transcriptionLocale,
                    dbQueue: dbQueue,
                    workspaceURL: workspaceURL,
                    processing: processing
                )
            } catch { setErrorMessage(error.localizedDescription, meetingId: meetingId) }
        }
    }

    static func stoppedBatchRecordingFailureMessage(
        stopResult: RecordingSessionController.StopResult?,
        persistenceResult: MeetingPersistenceStopResult
    ) -> String? {
        let recordingFailed = stopResult?.batchRecordingSucceeded != true
            || stopResult?.captureFailureMessage != nil
            || !persistenceResult.succeeded
        guard recordingFailed else { return nil }
        return stopResult?.batchFailureMessage
            ?? stopResult?.captureFailureMessage
            ?? persistenceResult.failureMessage.map(L10n.batchAudioWriteFailed)
            ?? L10n.batchAudioWriteFailed("")
    }

    func presentBatchTranscriptionConfirmation(
        sessionId: UUID,
        meetingId: UUID,
        suggestedLocaleIdentifier: String,
        dbQueue: (any WriteDatabase)?,
        workspaceURL: URL?,
        processing: RecordingProcessing? = nil
    ) {
        let details = makeBatchTranscriptionConfirmationDetails(
            meetingId: meetingId,
            dbQueue: dbQueue
        )
        if let dbQueue {
            batchSummaryContextsBySessionId[sessionId] = BatchSummaryContext(
                workspace: details.workspace,
                dbQueue: dbQueue,
                workspaceURL: workspaceURL,
                meetingName: details.meetingName
            )
        }
        let preferences = batchConfirmationPreferences(
            sessionId: sessionId,
            suggestedLocaleIdentifier: suggestedLocaleIdentifier,
            dbQueue: dbQueue
        )
        pendingBatchTranscriptionConfirmation = BatchTranscriptionConfirmation(
            sessionId: sessionId,
            meetingId: meetingId,
            suggestedLocaleIdentifier: preferences.localeIdentifier,
            initialLanguageSelection: preferences.languageSelection,
            automaticLanguageCandidateSnapshot: preferences.automaticLanguageCandidateSnapshot,
            initiallyGeneratesSummary: processing != nil || settings.generateSummaryAfterBatchTranscription,
            processingMethod: processing?.method,
            processingJobID: processing?.id,
            summaryGenerationOptions: processing?.options ?? details.summaryGenerationOptions,
            projectSelection: details.projectSelection
        )
        if processing?.automatic != true { openMainWindow() }
    }

    func batchTranscriptionPreferencesContext() -> BatchTranscriptionPreferencesContext {
        let settings = self.settings
        return BatchTranscriptionPreferencesContext(
            supportedLocales: supportedLocales,
            fallbackCandidates: BatchLanguageDetectionCandidateResolver.candidates(
                scope: settings.appLanguageScope, enabledLocaleIdentifiers: settings.enabledLanguageIdentifiers,
                supportedLocales: supportedLocales
            ).snapshot
        )
    }

    func batchConfirmationPreferences(
        sessionId: UUID,
        suggestedLocaleIdentifier: String,
        dbQueue: (any WriteDatabase)?,
        confirmationSessionIds: [UUID]? = nil
    ) -> BatchTranscriptionConfirmationPreferences {
        guard let dbQueue else { return .fallback(localeIdentifier: suggestedLocaleIdentifier) }
        let context = batchTranscriptionPreferencesContext()
        do {
            return try BatchTranscriptionPersistenceStore(database: dbQueue).confirmationPreferences(
                sessionId: sessionId,
                suggestedLocaleIdentifier: suggestedLocaleIdentifier,
                confirmationSessionIds: confirmationSessionIds,
                context: context
            )
        } catch {
            FeatureErrorReporter.capture(error, context: ["source": "batchConfirmationPreferences"])
            return .fallback(localeIdentifier: suggestedLocaleIdentifier)
        }
    }

    nonisolated static func pendingBatchRetranscriptionSessionIds(
        meetingId: UUID,
        dbQueue: any WriteDatabase
    ) async -> [UUID]? {
        try? await BatchTranscriptionPersistenceStore(database: dbQueue).pendingRetranscriptionIDs(meetingId: meetingId)
    }

    struct BatchSummaryContext {
        package let workspace: WorkspaceRecord?
        package let dbQueue: any WriteDatabase
        package let workspaceURL: URL?
        package let meetingName: String

        package init(workspace: WorkspaceRecord? = nil, dbQueue: any WriteDatabase, workspaceURL: URL? = nil, meetingName: String) {
            self.workspace = workspace
            self.dbQueue = dbQueue
            self.workspaceURL = workspaceURL
            self.meetingName = meetingName
        }
    }
}
