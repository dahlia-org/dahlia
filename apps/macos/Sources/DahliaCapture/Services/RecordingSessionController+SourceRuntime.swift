import DahliaFoundation
import Foundation

extension RecordingSessionController {
    func makeCaptureSession(
        for pipeline: AudioSourcePipeline, runtimeID: UUID, sessionId: UUID
    ) -> any AudioCaptureSession {
        captureFactory.makeSession(
            for: pipeline,
            onWarning: captureWarningHandler(source: pipeline.source, runtimeID: runtimeID, sessionId: sessionId),
            onUnexpectedStop: captureFailureHandler(source: pipeline.source, runtimeID: runtimeID, sessionId: sessionId)
        )
    }

    func startSourceRuntime(_ runtime: SourceRuntime, sessionId: UUID) async throws {
        let source = runtime.pipeline.source
        sourceRuntimes[source] = runtime
        attachAudioLevelMeter(to: runtime.pipeline, runtimeID: runtime.id, sessionId: sessionId)
        try await runtime.capture.start()
        try requireCurrentSourceRuntime(source: source, runtimeID: runtime.id, sessionId: sessionId)
    }

    func retireSourceRuntime(
        _ runtime: SourceRuntime,
        finalMode: TranscriptionMode
    ) async {
        let source = runtime.pipeline.source
        runtime.pipeline.router.removeAllConsumers()
        await runtime.pipeline.router.waitUntilIdle()
        if finalMode == .realtime {
            do {
                try await runtime.recognition?.finish()
            } catch {
                await onRuntimeFailure?(source, error.localizedDescription, true)
            }
        } else {
            await runtime.recognition?.cancel()
        }
    }

    func cancelSourcePipeline(
        _ preparation: SourcePipelinePreparation,
        attachment: RecognitionAttachment,
        capture: (any AudioCaptureSession)?,
        sessionId: UUID
    ) async {
        try? await capture?.stop()
        preparation.pipeline.router.removeAllConsumers()
        await preparation.pipeline.router.waitUntilIdle()
        if let prepared = attachment.preparedRecognition {
            discardPreparedRecognition(prepared, source: preparation.source, sessionId: sessionId)
        }
        await attachment.recognition?.cancel()
        if attachment.recognition == nil {
            await attachment.preparedRecognition?.session.cancel()
        }
    }
}
