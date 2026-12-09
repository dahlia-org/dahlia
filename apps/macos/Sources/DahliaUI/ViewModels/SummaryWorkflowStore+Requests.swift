import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation
import SwiftUI

package extension SummaryWorkflowStore {
    func summaryGenerationSourceAvailability(
        meetingIDs: Set<UUID>,
        dbQueue: (any WriteDatabase)? = nil
    ) async throws -> SummaryGenerationSourceAvailability {
        guard !meetingIDs.isEmpty, let dbQueue = dbQueue ?? currentDbQueue else {
            throw SummaryGenerationPreparationError.meetingUnavailable
        }
        let workspaces = try await MeetingReadStore(database: dbQueue).workspaces(meetingIDs: meetingIDs)
        guard Set(workspaces.map(\.id)).count == 1, let workspace = workspaces.first else {
            throw SummaryGenerationPreparationError.meetingUnavailable
        }
        let settings = AccountInferenceSettings(workspace: workspace, defaults: self.settings.preferences.defaults)
            .generationSettings(outputLanguage: workspace.generationSettings.outputLanguage)
        do {
            var availability = try await SummaryGenerationSourceAvailability.load(
                meetingIDs: meetingIDs,
                supportedSources: [.transcript],
                dbQueue: dbQueue
            )
            availability.generationSettings = settings
            return availability
        } catch {
            if error is CancellationError { throw error }
            try Task.checkCancellation()
            return SummaryGenerationSourceAvailability(
                generationSettings: settings,
                sourceCheckFailed: true,
                meetingCount: meetingIDs.count,
                transcriptCount: 0,
                audioCount: 0,
                supportedSources: []
            )
        }
    }

    func canRegenerateSummaries(meetingIds: Set<UUID>) -> Bool {
        canStartManualSummaryGeneration
            && meetingIds.contains { !isSummaryGenerating(meetingId: $0) }
    }

    func isSummaryGenerating(meetingId: UUID) -> Bool {
        summaryGeneratingMeetingIDs.contains(meetingId)
    }

    func dismissSummaryGenerationJob(_ jobID: UUID) {
        guard let job = summaryGenerationJobs.first(where: { $0.id == jobID }),
              job.hasFailure || job.isCancelled,
              job.isFinished else { return }
        if let persistFailureDismissal = job.persistFailureDismissal {
            Task {
                do {
                    await job.task?.value
                    try await persistFailureDismissal()
                    removeDismissedSummaryGenerationJob(job)
                } catch { setErrorMessage(L10n.processingFailureDismissalFailed, meetingId: job.meetingId) }
            }
        } else {
            removeDismissedSummaryGenerationJob(job)
        }
    }

    func removeDismissedSummaryGenerationJob(_ job: SummaryGenerationJob) {
        summaryGenerationJobs.removeAll { $0 === job }
        guard !job.transcriptionOnly else { return }
        let hasRemainingFailure = summaryGenerationJobs.contains { $0.meetingId == job.meetingId && $0.hasFailure }
        if !hasRemainingFailure, !isSummaryGenerating(meetingId: job.meetingId) {
            summaryErrorsByMeetingId.removeValue(forKey: job.meetingId)
        }
    }

    /// 確認画面で選択した設定を使って手動要約を実行する。
    @discardableResult
    func triggerManualSummary(options: SummaryGenerationOptions = .manual) -> Bool {
        triggerSummary(options: options)
    }

    /// DB に保存済みの複数ミーティングを、現在の画面選択を変更せず個別ジョブとして再生成する。
    func triggerManualSummaries(
        meetingIds: Set<UUID>,
        dbQueue: (any WriteDatabase)?,
        workspaceURL: URL?,
        options: SummaryGenerationOptions = .manual
    ) {
        guard canStartManualSummaryGeneration,
              let dbQueue else { return }

        for meetingId in meetingIds.sorted(by: { $0.uuidString < $1.uuidString })
            where !isSummaryGenerating(meetingId: meetingId) {
            do {
                let request = try makePersistedSummaryRequest(
                    meetingId: meetingId,
                    dbQueue: dbQueue,
                    workspaceURL: workspaceURL,
                    options: options,
                    telemetryTrigger: .manual
                )
                startSummaryGeneration(request)
            } catch {
                recordSummaryPreparationFailure(
                    error.localizedDescription,
                    meetingId: meetingId,
                    dbQueue: dbQueue
                )
            }
        }
    }

    func triggerSummary(options: SummaryGenerationOptions) -> Bool {
        guard canGenerateSummary, let context = context(),
              let meetingId = currentMeetingId,
              let dbQueue = currentDbQueue else { return false }
        let workspaceURL = currentWorkspaceURL
        saveNoteImmediately()

        let meetingName = (try? MeetingReadStore(database: dbQueue).fetchMeeting(id: meetingId)?.name.nilIfBlank)
            ?? L10n.newMeeting
        let project = try? currentProjectId.flatMap(ProjectStore(dbQueue: dbQueue).fetchProject(id:))
        let request = SummaryGenerationRequest(
            meetingId: meetingId,
            meetingName: meetingName,
            dbQueue: dbQueue,
            projectURL: currentProjectURL,
            projectName: project?.path ?? selectedProjectName ?? "",
            projectDescription: project?.description,
            recordingStartedAt: context.timeBase,
            workspaceURL: workspaceURL,
            recordingSessions: context.recordingSessions,
            options: options,
            generationSettings: .current(detailLevel: options.detailLevel),
            retriesFailedPersistence: true,
            telemetryTrigger: .manual
        )
        requestShowSummaryTab = true
        return startSummaryGeneration(request)
    }

    func generatePendingBatchSummaryIfReady(
        meetingId: UUID,
        precedingAutomaticRequest: SummaryGenerationRequest? = nil
    ) {
        let selection = summaryRequests.takeReady(
            meetingID: meetingId, blocked: context()?.isDeletingScreenshots == true,
            preceding: precedingAutomaticRequest.map {
                .init(database: $0.dbQueue, workspaceURL: $0.workspaceURL, options: $0.options)
            }
        )
        if precedingAutomaticRequest != nil {
            for pending in summaryRequests.pendingRequests {
                summaryGenerationJobs.first(where: { $0.id == pending.jobID })?.configureExports(pending.options.exportOptions)
            }
        }
        guard let selection else { return }
        let first = selection.first
        let options = selection.options
        guard let job = summaryGenerationJobs.first(where: { $0.id == first.jobID }) else { return }
        let redundantJobIDs = selection.redundantJobIDs
        do {
            let request = try makePersistedSummaryRequest(
                meetingId: meetingId,
                dbQueue: first.dbQueue,
                workspaceURL: first.workspaceURL,
                options: options,
                generationSettings: first.generationSettings.applying(detailLevel: options.detailLevel),
                telemetryTrigger: .automaticAfterBatch
            )
            summaryGenerationJobs.removeAll { redundantJobIDs.contains($0.id) }
            startSummaryGeneration(request, job: job)
        } catch {
            summaryGenerationJobs.removeAll { redundantJobIDs.contains($0.id) }
            job.task = Task {
                await failSummaryGeneration(error.localizedDescription, dbQueue: first.dbQueue, job: job)
                job.task = nil
                generatePendingBatchSummaryIfReady(meetingId: meetingId)
            }
        }
    }

    func generatePendingBatchSummariesIfReady() {
        let meetingIDs = summaryRequests.pendingMeetingIDs
        for meetingID in meetingIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
            generatePendingBatchSummaryIfReady(meetingId: meetingID)
        }
    }

    func removeSessionAliases(for request: PendingBatchSummaryRequest) {
        summaryRequests.remove(request)
    }

    func makePersistedSummaryRequest(
        meetingId: UUID,
        dbQueue: any WriteDatabase,
        workspaceURL: URL?,
        options: SummaryGenerationOptions,
        generationSettings: SummaryGenerationSettings? = nil,
        telemetryTrigger: UsageTelemetryEvent.SummaryTrigger
    ) throws -> SummaryGenerationRequest {
        try makePersistedSummaryRequest(
            meetingId: meetingId, dbQueue: dbQueue, workspaceURL: workspaceURL,
            options: options, generationSettings: generationSettings, telemetryTrigger: telemetryTrigger,
            snapshot: MeetingReadStore(database: dbQueue).fetchSummaryContext(meetingID: meetingId)
        )
    }

    func makePersistedSummaryRequest(
        meetingId: UUID,
        dbQueue: any WriteDatabase,
        workspaceURL: URL?,
        options: SummaryGenerationOptions,
        generationSettings: SummaryGenerationSettings?,
        telemetryTrigger: UsageTelemetryEvent.SummaryTrigger,
        snapshot: MeetingReadStore.SummaryContext
    ) throws -> SummaryGenerationRequest {
        try SummaryWorkflowRequest.persisted(
            meetingId: meetingId, database: dbQueue, workspaceURL: workspaceURL,
            options: options, generationSettings: generationSettings ?? .current(detailLevel: options.detailLevel),
            telemetryTrigger: telemetryTrigger,
            snapshot: snapshot
        )
    }

    func recordSummaryPreparationFailure(
        _ message: String,
        meetingId: UUID,
        dbQueue: any WriteDatabase
    ) {
        let meetingName = (try? MeetingReadStore(database: dbQueue).fetchMeeting(id: meetingId)?.name.nilIfBlank)
            ?? L10n.newMeeting
        let job = SummaryGenerationJob(meetingId: meetingId, meetingName: meetingName)
        job.progress.summaryGeneration = .failed(message)
        job.progress.workspaceExport = .skipped
        summaryGenerationJobs.append(job)
        summaryErrorsByMeetingId[meetingId] = message
    }

}
