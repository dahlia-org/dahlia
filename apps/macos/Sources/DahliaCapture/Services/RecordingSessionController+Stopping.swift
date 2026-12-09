@preconcurrency import AVFoundation
import CoreAudio
import CoreMedia
import DahliaFoundation
import Foundation

extension RecordingSessionController {
    package func stop() async throws -> StopResult {
        guard case let .capturing(snapshot) = state else {
            throw RecordingSessionControllerError.sessionNotActive
        }
        state = .stopping(snapshot)
        invalidateAllAudioLevelDeliveries()

        let firstCaptureFailure = await stopCaptures()
        await drainRouters()
        let recognitionFailure = await finishRecognitions(
            isFatal: snapshot.plan.finalMode == .realtime
        )
        let captureFailureMessage = firstCaptureFailure?.localizedDescription
        let batchResult = await finishBatchRecording(
            sessionId: snapshot.sessionId,
            captureFailureMessage: captureFailureMessage
        )
        if snapshot.plan.finalMode == .realtime {
            if let firstCaptureFailure {
                throw firstCaptureFailure
            }
            if let recognitionFailure {
                throw recognitionFailure
            }
        }
        sourceRuntimes.removeAll()
        batchRecording = nil
        return StopResult(
            sessionId: snapshot.sessionId,
            finalMode: snapshot.plan.finalMode,
            batchRecordingSucceeded: batchResult.succeeded,
            batchFailureMessage: batchResult.failureMessage,
            captureFailureMessage: captureFailureMessage
        )
    }

    private func drainRouters() async {
        for runtime in sourceRuntimes.values {
            runtime.pipeline.router.removeAllConsumers()
        }
        for runtime in sourceRuntimes.values {
            await runtime.pipeline.router.waitUntilIdle()
        }
    }

    private func finishRecognitions(isFatal: Bool) async -> Error? {
        var firstFailure: Error?
        for source in RecordingSessionPlanner.sortedSources(sourceRuntimes.keys) {
            guard let recognition = sourceRuntimes[source]?.recognition else { continue }
            do {
                try await recognition.finish()
            } catch {
                firstFailure = firstFailure ?? error
                await onRuntimeFailure?(
                    source,
                    error.localizedDescription,
                    isFatal
                )
            }
        }
        return firstFailure
    }

    private func finishBatchRecording(
        sessionId: UUID,
        captureFailureMessage: String?
    ) async -> (succeeded: Bool, failureMessage: String?) {
        var succeeded = batchRuntimeFailureMessage == nil
        var failureMessage = batchRuntimeFailureMessage
        if let batchRecording {
            do {
                try await batchRecording.finish()
            } catch {
                succeeded = false
                failureMessage = failureMessage ?? error.localizedDescription
            }
        }
        if let recordingFailureMessage = failureMessage ?? captureFailureMessage {
            await batchScheduler?.recordRecordingFailure(
                sessionId: sessionId,
                message: recordingFailureMessage
            )
        }
        return (succeeded, failureMessage)
    }

    private func stopCaptures() async -> Error? {
        var firstFailure: Error?
        for source in RecordingSessionPlanner.sortedSources(sourceRuntimes.keys) {
            do {
                try await sourceRuntimes[source]?.capture.stop()
            } catch {
                firstFailure = firstFailure ?? error
            }
        }
        return firstFailure
    }

    // persistence終了後にセッションをidleへ戻す。batch enqueueはユーザー確認後に行う。
}
