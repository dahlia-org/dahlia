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
    // 現在選択中のプロジェクト名。

    // MARK: - Summary Generation

    #if DEBUG
        func restoreRecordingProcessingForTesting(dbQueue: any WriteDatabase) async throws {
            try await batch.restoreRecordingProcessing(dbQueue: dbQueue)
        }

        func registerPendingBatchSummaryForTesting(
            sessionID: UUID,
            meetingID: UUID,
            options: SummaryGenerationOptions,
            dbQueue: any WriteDatabase,
            workspaceURL: URL,
            generationSettings: SummaryGenerationSettings? = nil,
            processing: RecordingProcessing? = nil
        ) {
            let meetingName = (try? MeetingRepository(dbQueue: dbQueue).fetchMeeting(id: meetingID)?.name.nilIfBlank)
                ?? L10n.newMeeting
            let job = processing.map {
                let job = SummaryGenerationJob(
                    id: $0.id,
                    meetingId: meetingID,
                    meetingName: meetingName,
                    includesTranscription: true,
                    transcriptionOnly: $0.transcriptionOnly == true
                )
                job.recordingSessionID = sessionID
                summaries.configureRecordingProcessingActions(job: job, dbQueue: dbQueue, workspaceURL: workspaceURL)
                return job
            } ?? batch.makeBatchSummaryGenerationJob(meetingID: meetingID, options: options, meetingName: meetingName)
            summaries.summaryRequests.insert(SummaryRequestQueue.Pending(
                sessionID: sessionID,
                meetingId: meetingID,
                options: options,
                dbQueue: dbQueue,
                workspaceURL: workspaceURL,
                jobID: job.id, recordingSessionID: job.recordingSessionID,
                generationSettings: generationSettings ?? .current(detailLevel: options.detailLevel)
            ))
            summaries.summaryGenerationJobs.append(job)
        }

        func registerConfirmedBatchSummarySessionsForTesting(
            anchorSessionID: UUID,
            sessionIDs: [UUID]
        ) {
            guard let request = summaries.summaryRequests[anchorSessionID] else { return }
            batch.registerConfirmedBatchSummarySessions(
                anchorSessionID: anchorSessionID,
                result: BatchTranscriptionConfirmationService.Result(
                    meetingId: request.meetingId,
                    sessionIds: sessionIDs
                )
            )
        }

        func confirmPendingBatchSummaryForTesting(
            sessionID: UUID,
            meetingID: UUID,
            options: SummaryGenerationOptions
        ) {
            batch.updatePendingBatchSummaryRequest(
                sessionID: sessionID,
                meetingID: meetingID,
                options: options
            )
            batch.batchSummaryContextsBySessionId.removeValue(forKey: sessionID)
        }

        var completedBatchSummarySessionCountForTesting: Int {
            summaries.summaryRequests.completedSessionCount
        }

        var pendingBatchSummaryRequestCountForTesting: Int {
            summaries.summaryRequests.pendingSessionCount
        }

        func setScreenshotDeletionInProgressForTesting(_ isInProgress: Bool) {
            screenshotCapture.setDeletionInProgressForTesting(isInProgress)
        }
    #endif

}
