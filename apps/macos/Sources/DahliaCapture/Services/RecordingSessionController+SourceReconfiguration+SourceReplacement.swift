@preconcurrency import AVFoundation
import CoreMedia
import DahliaFoundation
import Foundation

extension RecordingSessionController {
    func replaceSource(
        _ previousRuntime: SourceRuntime,
        with configuration: SourceConfiguration,
        transcriptionLocale: Locale,
        liveRecognitionLocale: Locale,
        snapshot: Snapshot,
        translateSegment: ProgressiveSegmentTranslationHandler?
    ) async throws -> Snapshot {
        let preparation = try await prepareSourcePipeline(
            configuration,
            locale: liveRecognitionLocale,
            snapshot: snapshot,
            translateSegment: translateSegment
        )
        try await activateReplacement(
            previousRuntime,
            preparation: preparation,
            locale: transcriptionLocale,
            snapshot: snapshot
        )
        await retirePreviousRuntime(previousRuntime, finalMode: snapshot.plan.finalMode)

        guard case let .capturing(finalSnapshot) = state,
              finalSnapshot.sessionId == snapshot.sessionId else {
            throw RecordingSessionControllerError.sessionNotActive
        }
        return finalSnapshot
    }

    private func activateReplacement(
        _ previousRuntime: SourceRuntime,
        preparation: SourcePipelinePreparation,
        locale: Locale,
        snapshot: Snapshot
    ) async throws {
        var attachment = RecognitionAttachment(
            preparedRecognition: preparation.preparedRecognition,
            recognition: nil
        )
        var runtimeID: UUID?
        var capture: (any AudioCaptureSession)?
        var didAttemptPreviousCaptureStop = false
        var batchRangeOrigin: BatchRecordingRangeOrigin?
        do {
            guard sourceRuntimes[preparation.source]?.id == previousRuntime.id else {
                throw RecordingSessionControllerError.sessionNotActive
            }
            let replacementRuntimeID = try beginSourceRuntimeGeneration(
                source: preparation.source,
                sessionId: snapshot.sessionId
            )
            runtimeID = replacementRuntimeID
            let replacementCapture = makeReplacementCapture(preparation, runtimeID: replacementRuntimeID, sessionId: snapshot.sessionId)
            capture = replacementCapture

            didAttemptPreviousCaptureStop = true
            try await previousRuntime.capture.stop()
            if batchRecording != nil {
                previousRuntime.pipeline.router.setBatchConsumer(nil)
                await previousRuntime.pipeline.router.waitUntilIdle()
            }
            try requirePreviousRuntimeDuringReplacement(
                previousRuntime,
                source: preparation.source,
                replacementRuntimeID: replacementRuntimeID,
                sessionId: snapshot.sessionId
            )
            batchRangeOrigin = try await beginBatchRange(
                for: preparation,
                locale: locale,
                snapshot: snapshot,
                continuingFromActiveRange: true
            )
            attachment = try await attachRecognition(
                preparation.preparedRecognition,
                to: preparation.pipeline,
                source: preparation.source,
                snapshot: snapshot
            )

            sourceRuntimes[preparation.source] = SourceRuntime(
                id: replacementRuntimeID,
                pipeline: preparation.pipeline,
                capture: replacementCapture,
                recognition: attachment.recognition,
                batchRangeOrigin: batchRangeOrigin
            )
            attachAudioLevelMeter(
                to: preparation.pipeline,
                runtimeID: replacementRuntimeID,
                sessionId: snapshot.sessionId
            )
            try await replacementCapture.start()
            try requireCurrentSourceRuntime(
                source: preparation.source,
                runtimeID: replacementRuntimeID,
                sessionId: snapshot.sessionId
            )
            _ = try commitCurrentSources(
                sessionId: snapshot.sessionId,
                expectedSource: preparation.source,
                runtimeID: replacementRuntimeID
            )
        } catch {
            try await rollbackReplacement(
                previousRuntime,
                preparation: preparation,
                attachment: attachment,
                runtimeID: runtimeID,
                capture: capture,
                didAttemptPreviousCaptureStop: didAttemptPreviousCaptureStop,
                locale: locale,
                sessionId: snapshot.sessionId
            )
            throw error
        }
    }

    private func rollbackReplacement(
        _ previousRuntime: SourceRuntime,
        preparation: SourcePipelinePreparation,
        attachment: RecognitionAttachment,
        runtimeID: UUID?,
        capture: (any AudioCaptureSession)?,
        didAttemptPreviousCaptureStop: Bool,
        locale: Locale,
        sessionId: UUID
    ) async throws {
        if let runtimeID,
           sourceRuntimes[preparation.source]?.id == runtimeID {
            invalidateAudioLevelDelivery(for: preparation.source)
            sourceRuntimes[preparation.source] = nil
        } else if sourceRuntimes[preparation.source]?.id == previousRuntime.id {
            if didAttemptPreviousCaptureStop {
                sourceRuntimes[preparation.source] = nil
            } else {
                sourceRuntimeGenerations[preparation.source] = previousRuntime.id
            }
        }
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
        guard didAttemptPreviousCaptureStop else { return }
        let restoredRangeOrigin = await restoreBatchRangeIfNeeded(previousRuntime, locale: locale)
        try await restorePreviousRuntime(
            previousRuntime,
            source: preparation.source,
            batchRangeOrigin: restoredRangeOrigin ?? previousRuntime.batchRangeOrigin,
            sessionId: sessionId
        )
    }

    private func restoreBatchRangeIfNeeded(
        _ previousRuntime: SourceRuntime,
        locale: Locale
    ) async -> BatchRecordingRangeOrigin? {
        guard let batchRecording else { return nil }
        let source = previousRuntime.pipeline.source
        previousRuntime.pipeline.router.setBatchConsumer(nil)
        await previousRuntime.pipeline.router.waitUntilIdle()
        do {
            let attachment = try await batchRecording.beginRangeConsumer(
                source: source,
                locale: locale,
                at: .now,
                continuingFromActiveRange: false
            )
            previousRuntime.pipeline.router.setBatchConsumer(attachment.consumer)
            return attachment.origin
        } catch {
            previousRuntime.pipeline.router.setBatchConsumer(nil)
            if batchRuntimeFailureMessage == nil {
                batchRuntimeFailureMessage = error.localizedDescription
            }
            await onRuntimeFailure?(source, error.localizedDescription, false)
            return nil
        }
    }

    private func retirePreviousRuntime(
        _ previousRuntime: SourceRuntime,
        finalMode: TranscriptionMode
    ) async {
        let source = previousRuntime.pipeline.source
        previousRuntime.pipeline.router.removeAllConsumers()
        await previousRuntime.pipeline.router.waitUntilIdle()
        if finalMode == .realtime {
            do {
                try await previousRuntime.recognition?.finish()
            } catch {
                await onRuntimeFailure?(source, error.localizedDescription, true)
            }
        } else {
            await previousRuntime.recognition?.cancel()
        }
    }

    private func makeReplacementCapture(
        _ preparation: SourcePipelinePreparation, runtimeID: UUID, sessionId: UUID
    ) -> any AudioCaptureSession {
        captureFactory.makeSession(
            for: preparation.pipeline,
            onWarning: captureWarningHandler(
                source: preparation.source,
                runtimeID: runtimeID,
                sessionId: sessionId
            ),
            onUnexpectedStop: captureFailureHandler(
                source: preparation.source,
                runtimeID: runtimeID,
                sessionId: sessionId
            )
        )
    }

}
