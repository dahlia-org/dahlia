import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Foundation

package protocol PostRecordingTranscriptionQueue: Sendable {
    func enqueue(sessionId: UUID) async
    func cancel(sessionId: UUID) async
    func confirmAndEnqueue(
        sessionId: UUID,
        processing: RecordingProcessing?,
        expectedProcessingJobID: UUID?,
        languageSelection: BatchTranscriptionLanguageSelection,
        automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?,
        onConfirmed: @Sendable (BatchTranscriptionConfirmationService.Result) async throws -> Void
    ) async throws
}

extension BatchTranscriptionCoordinator: PostRecordingTranscriptionQueue {}
