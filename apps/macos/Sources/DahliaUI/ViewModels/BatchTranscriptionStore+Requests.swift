import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation

package extension BatchTranscriptionStore {
    func retryBatchTranscriptionRecovery() {
        guard batchTranscriptionRecoveryTask == nil,
              let coordinator = batchTranscriptionCoordinator else { return }
        batchTranscriptionRecoveryTask = Task { [weak self] in
            guard let self else { return }
            defer { batchTranscriptionRecoveryTask = nil }
            do {
                try await coordinator.recoverAndEnqueue()
                if let dbQueue = recordingProcessingDatabaseQueue {
                    try await restoreRecordingProcessing(dbQueue: dbQueue)
                }
                guard !Task.isCancelled else { return }
                batchTranscriptionRecoveryAlert = nil
                await onBatchTranscriptionRecoveryCompleted?()
            } catch {
                FeatureErrorReporter.capture(error, context: ["source": "batchTranscriptionStartupRecovery"])
                batchTranscriptionRecoveryAlert = BatchTranscriptionRecoveryAlert(
                    message: error.localizedDescription
                )
            }
        }
    }

    func retryBatchTranscription() {
        switch batchTranscriptionState {
        case let .failed(sessionId, _), let .interrupted(sessionId, false):
            guard canStartOrResumeBatchTranscription,
                  let meetingId = currentMeetingId else { return }
            presentBatchTranscriptionConfirmation(
                sessionId: sessionId,
                meetingId: meetingId,
                suggestedLocaleIdentifier: transcriptionLocale,
                dbQueue: currentDbQueue,
                workspaceURL: currentWorkspaceURL
            )
        case let .retranscriptionFailed(sessionId, _), let .interrupted(sessionId, true):
            guard let meetingId = currentMeetingId,
                  let dbQueue = currentDbQueue else { return }
            let expectedState = batchTranscriptionState
            Task {
                let sessionIds = await (try? BatchTranscriptionReadStore.fetchRetryableBatchSessionIds(
                    meetingId: meetingId,
                    state: expectedState,
                    dbQueue: dbQueue
                )) ?? []
                guard !sessionIds.isEmpty,
                      currentMeetingId == meetingId,
                      batchTranscriptionState == expectedState else { return }
                retranscribableBatchSessionIds = sessionIds
                presentBatchRetranscriptionConfirmation(
                    sessionId: sessionIds.contains(sessionId) ? sessionId : sessionIds[sessionIds.count - 1],
                    sessionIds: sessionIds,
                    meetingId: meetingId
                )
            }
        default:
            return
        }
    }

    func presentBatchRetranscriptionConfirmation() {
        guard canRetranscribeBatchAudio,
              let meetingId = currentMeetingId,
              let sessionId = retranscribableBatchSessionIds.last else { return }
        presentBatchRetranscriptionConfirmation(
            sessionId: sessionId,
            sessionIds: retranscribableBatchSessionIds,
            meetingId: meetingId
        )
    }

    func presentAvailableBatchRetranscription() {
        guard !isListening else { return }
        switch batchTranscriptionState {
        case .awaitingConfirmation:
            presentBatchTranscriptionConfirmation()
        case .failed, .retranscriptionFailed, .interrupted:
            retryBatchTranscription()
        default:
            presentBatchRetranscriptionConfirmation()
        }
    }

    func presentBatchRetranscriptionConfirmation(
        sessionId: UUID,
        sessionIds: [UUID],
        meetingId: UUID,
        dbQueue suppliedDbQueue: AppDataStore? = nil,
        workspaceURL suppliedWorkspaceURL: URL? = nil
    ) {
        let dbQueue = suppliedDbQueue ?? currentDbQueue
        let workspaceURL = suppliedWorkspaceURL ?? currentWorkspaceURL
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
            suggestedLocaleIdentifier: transcriptionLocale,
            dbQueue: dbQueue,
            confirmationSessionIds: sessionIds
        )
        pendingBatchTranscriptionConfirmation = BatchTranscriptionConfirmation(
            sessionId: sessionId,
            meetingId: meetingId,
            suggestedLocaleIdentifier: preferences.localeIdentifier,
            initialLanguageSelection: .automatic,
            automaticLanguageCandidateSnapshot: preferences.automaticLanguageCandidateSnapshot,
            purpose: .retranscription(sessionIds: sessionIds),
            initiallyGeneratesSummary: false,
            summaryGenerationOptions: details.summaryGenerationOptions,
            projectSelection: details.projectSelection
        )
    }

    func batchTranscriptionLocaleOptions(preferredIdentifier: String) -> [Locale] {
        var locales = supportedLocales
        if !locales.contains(where: { $0.identifier == preferredIdentifier }) {
            locales.append(Locale(identifier: preferredIdentifier))
        }
        return locales.sortedByLocalizedName()
    }

    func batchTranscriptionAutomaticLanguageCandidates(
        snapshot: BatchLanguageDetectionCandidateSnapshot? = nil
    ) -> BatchLanguageDetectionCandidates {
        if let snapshot {
            return BatchLanguageDetectionCandidateResolver.candidates(
                snapshot: snapshot,
                supportedLocales: supportedLocales
            )
        }
        let settings = self.settings
        return BatchLanguageDetectionCandidateResolver.candidates(
            scope: settings.appLanguageScope,
            enabledLocaleIdentifiers: settings.enabledLanguageIdentifiers,
            supportedLocales: supportedLocales
        )
    }

    struct BatchTranscriptionConfirmationDetails {
        package var workspace: WorkspaceRecord?
        package let summaryGenerationOptions: SummaryGenerationOptions
        package let projectSelection: BatchTranscriptionProjectSelection
        package let meetingName: String

        package init(
            workspace: WorkspaceRecord? = nil,
            summaryGenerationOptions: SummaryGenerationOptions,
            projectSelection: BatchTranscriptionProjectSelection,
            meetingName: String
        ) {
            self.workspace = workspace
            self.summaryGenerationOptions = summaryGenerationOptions
            self.projectSelection = projectSelection
            self.meetingName = meetingName
        }
    }

    func makeBatchTranscriptionConfirmationDetails(
        meetingId: UUID,
        dbQueue: AppDataStore?
    ) -> BatchTranscriptionConfirmationDetails {
        guard let dbQueue else {
            return BatchTranscriptionConfirmationDetails(
                summaryGenerationOptions: settings.values.batchSummaryGenerationOptions(),
                projectSelection: .unavailable,
                meetingName: L10n.newMeeting
            )
        }

        do {
            let snapshot = try MeetingReadStore(database: dbQueue).batchPreparation(meetingId: meetingId)
            return BatchTranscriptionConfirmationDetails(
                workspace: snapshot.2,
                summaryGenerationOptions: .init(
                    exportOptions: settings.values.batchSummaryGenerationOptions().exportOptions,
                    detailLevel: snapshot.2
                        .map { AccountInferenceSettings(workspace: $0, defaults: self.settings.preferences.defaults).summary.detailLevel }
                ),
                projectSelection: BatchTranscriptionProjectSelection(
                    projects: FlatProjectRow.buildRows(fromRecords: snapshot.1),
                    selectedProjectId: snapshot.0.projectId,
                    errorMessage: nil
                ),
                meetingName: snapshot.0.name.nilIfBlank ?? L10n.newMeeting
            )
        } catch {
            return BatchTranscriptionConfirmationDetails(
                summaryGenerationOptions: settings.values.batchSummaryGenerationOptions(),
                projectSelection: BatchTranscriptionProjectSelection(
                    projects: [],
                    selectedProjectId: nil,
                    errorMessage: error.localizedDescription
                ),
                meetingName: L10n.newMeeting
            )
        }
    }

    func assignPendingBatchTranscriptionProject(_ projectId: UUID?) -> String? {
        guard let confirmation = pendingBatchTranscriptionConfirmation else { return L10n.meetingUnavailable }
        if let errorMessage = confirmation.projectSelection.errorMessage { return errorMessage }
        guard let context = batchSummaryContextsBySessionId[confirmation.sessionId] else { return nil }

        do {
            let repository = MeetingRepository(dbQueue: context.dbQueue)
            guard let meeting = try repository.fetchMeeting(id: confirmation.meetingId),
                  let workspace = try repository.fetchAllWorkspaces().first(where: { $0.id == meeting.workspaceId }) else {
                return L10n.meetingUnavailable
            }
            guard meeting.projectId != projectId else { return nil }

            try ProjectWorkspaceService(repository: repository, workspace: workspace)
                .moveMeeting(id: meeting.id, toProjectId: projectId)

            if currentMeetingId == meeting.id, currentDbQueue === context.dbQueue {
                let project = try projectId.flatMap(repository.fetchProject(id:))
                actions.setProject(
                    project.flatMap { project in
                        context.workspaceURL?.appending(path: project.path, directoryHint: .isDirectory)
                    },
                    projectId,
                    project?.path
                )
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
