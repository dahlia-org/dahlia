import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation

package extension BatchTranscriptionStore {
    func refreshBatchTranscriptionState(meetingId: UUID, dbQueue: any WriteDatabase) throws {
        let (state, retryableSessionIds) = try BatchTranscriptionReadStore.state(meetingId: meetingId, dbQueue: dbQueue)
        guard currentMeetingId == meetingId else { return }
        batchTranscriptionState = state
        retranscribableBatchSessionIds = retryableSessionIds
    }

    func handleBatchTranscriptionUpdate(_ update: BatchTranscriptionUpdate) async {
        recordBatchTranscriptionTelemetry(update.state)
        let isVisibleMeeting = currentMeetingId == update.meetingId
        if !isVisibleMeeting, update.state.changesUnprocessedRecordingsProjection {
            offscreenBatchTranscriptionChangeToken &+= 1
        }
        if isVisibleMeeting,
           !(isBatchRecording && recordingMeetingId == update.meetingId) {
            batchTranscriptionState = update.state
            switch update.state {
            case .failed, .retranscriptionFailed, .interrupted:
                let sessionIds = await (try? BatchTranscriptionReadStore.fetchRetryableBatchSessionIds(
                    meetingId: update.meetingId,
                    state: update.state,
                    dbQueue: currentDbQueue
                )) ?? []
                if currentMeetingId == update.meetingId, batchTranscriptionState == update.state {
                    retranscribableBatchSessionIds = sessionIds
                }
            default:
                break
            }
        }
        await updatePendingBatchSummaryProgress(for: update)
        do {
            try await postRecordingPipeline?.handleBatchUpdate(update)
        } catch {
            setErrorMessage(error.localizedDescription, meetingId: update.meetingId)
        }
        guard case .completed = update.state else { return }
        if isVisibleMeeting, canReloadMeetingAfterBatchCompletion(update.meetingId) {
            await actions.reloadMeeting(update.meetingId)
        }
        summaries.generatePendingBatchSummaryIfReady(meetingId: update.meetingId)
    }

    func recordBatchTranscriptionTelemetry(_ state: BatchTranscriptionState) {
        let sessionID = state.sessionId
        switch state {
        case .queued, .running:
            guard activeBatchTelemetrySessionIDs.insert(sessionID).inserted else { return }
            usageTelemetryReporter(.transcription(.started, mode: .batch))
        case .completed:
            guard activeBatchTelemetrySessionIDs.remove(sessionID) != nil else { return }
            usageTelemetryReporter(.transcription(.completed, mode: .batch))
        case .failed, .retranscriptionFailed, .interrupted:
            guard activeBatchTelemetrySessionIDs.remove(sessionID) != nil else { return }
            usageTelemetryReporter(.transcription(.failed(.transcription), mode: .batch))
        case .recording, .awaitingConfirmation:
            break
        }
    }

    func updatePendingBatchSummaryProgress(for update: BatchTranscriptionUpdate) async {
        guard let request = summaries.summaryRequests.update(update),
              let job = summaries.summaryGenerationJobs.first(where: { $0.id == request.jobID }) else { return }
        switch update.state {
        case .interrupted:
            await failBatchTranscription(in: job, message: L10n.batchTranscriptionInterrupted, dbQueue: request.dbQueue)
        case let .failed(_, message), let .retranscriptionFailed(_, message):
            await failBatchTranscription(in: job, message: message, dbQueue: request.dbQueue)
        default:
            updateBatchSummaryJobProgress(request)
        }
    }

    func updateBatchSummaryJobProgress(_ request: SummaryRequestQueue.Pending) {
        guard let job = summaries.summaryGenerationJobs.first(where: { $0.id == request.jobID }) else { return }
        job.progress.transcription = request.isTranscriptionCompleted ? .completed : .running
        job.progress.transcriptionProgress = request.isTranscriptionCompleted ? nil : request.transcriptionProgress
    }

    func canReloadMeetingAfterBatchCompletion(_ meetingId: UUID) -> Bool {
        !isListening || recordingMeetingId != meetingId
    }

}
