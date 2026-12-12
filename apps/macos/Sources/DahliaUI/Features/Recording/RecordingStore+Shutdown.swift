import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation

package extension RecordingStore {
    func stopSummaryWorkForTermination() async {
        await summaries.stop()
    }

    func prepareForTermination() async -> String? {
        isTerminationRequested = true
        details.saveNoteImmediately()
        if let error = await details.meetingEdits.drain() {
            isTerminationRequested = false
            return error
        }
        while case .starting = recordingLifecycle {
            try? await Task.sleep(for: .milliseconds(20))
        }
        if case .recording = recordingLifecycle {
            stopListening()
        }
        await recordingStopTask?.value
        guard await retryFailedPersistenceIfNeeded() else {
            isTerminationRequested = false
            return errorMessages[failedPersistenceMeetingId] ?? L10n.recordingPersistenceRetryFailed
        }
        await meetingEvents.pending?.value
        do {
            try await batch.batchTranscriptionCoordinator?.shutdown()
            return nil
        } catch {
            isTerminationRequested = false
            FeatureErrorReporter.capture(error, context: ["source": "batchTranscriptionTerminationPersistence"])
            return error.localizedDescription
        }
    }

    #if DEBUG
        func setFailedPersistenceServiceForTesting(_ service: MeetingPersistenceService) {
            failedPersistenceService = service
            failedPersistenceTranscriptStore = store
            failedPersistenceMeetingId = service.meetingId
        }

        func setBatchTranscriptionCoordinatorForTesting(_ coordinator: BatchTranscriptionCoordinator) {
            batch.batchTranscriptionCoordinator = coordinator
        }
    #endif

}
