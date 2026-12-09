import DahliaFoundation
import Foundation
import os

package extension RecordingSessionController {
    func attachAudioLevelMeter(
        to pipeline: AudioSourcePipeline,
        runtimeID: UUID,
        sessionId: UUID
    ) {
        let source = pipeline.source
        audioLevelDeliveryGates[source]?.supersede()
        let deliveryGate = RecordingAudioLevelDeliveryGate()
        audioLevelDeliveryGates[source] = deliveryGate
        let worker = AudioLevelMeteringWorker(source: source) { [weak self] source, level in
            await self?.handleAudioLevel(
                source: source,
                level: level,
                runtimeID: runtimeID,
                sessionId: sessionId,
                deliveryGate: deliveryGate
            )
        }
        pipeline.router.setMeteringWorker(worker)
    }

    private func handleAudioLevel(
        source: RecordingAudioSource,
        level: Double,
        runtimeID: UUID,
        sessionId: UUID,
        deliveryGate: RecordingAudioLevelDeliveryGate
    ) async {
        guard state.belongs(to: sessionId),
              sourceRuntimeGenerations[source] == runtimeID,
              sourceRuntimes[source]?.id == runtimeID,
              audioLevelDeliveryGates[source] === deliveryGate,
              let onAudioLevel else { return }
        await deliveryGate.deliver(source: source, level: level, handler: onAudioLevel)
    }

    func invalidateAudioLevelDelivery(for source: RecordingAudioSource) {
        audioLevelDeliveryGates[source]?.invalidate()
    }

    func invalidateAllAudioLevelDeliveries() {
        audioLevelDeliveryGates.values.forEach { $0.invalidate() }
        audioLevelDeliveryGates.removeAll()
    }

    func resetAudioLevelProjection(for source: RecordingAudioSource) {
        guard let deliveryGate = audioLevelDeliveryGates[source],
              let onAudioLevel else { return }
        deliveryGate.invalidate()
        Task { @MainActor in
            deliveryGate.deliverReset(source: source, handler: onAudioLevel)
        }
    }

    func startRecognition(
        _ recognition: any ProgressiveRecognitionSession,
        source: RecordingAudioSource,
        snapshot: Snapshot
    ) async throws {
        guard let onEvent else {
            throw RecordingSessionControllerError.sessionNotPrepared
        }
        let pipelineID = recognition.pipelineID
        pendingRecognitionStarts[pipelineID] = PendingRecognitionStart(
            source: source,
            sessionId: snapshot.sessionId,
            failureMessage: nil
        )
        do {
            try await recognition.start(
                recordingStartTime: snapshot.startedAt,
                recordingSessionId: snapshot.sessionId
            ) { [weak self] event in
                await self?.handleRecognitionEvent(
                    event,
                    expectedPipelineID: pipelineID,
                    expectedSource: source,
                    sessionId: snapshot.sessionId,
                    onEvent: onEvent
                )
            }
        } catch {
            discardPendingRecognitionStart(
                pipelineID: pipelineID,
                source: source,
                sessionId: snapshot.sessionId
            )
            throw error
        }
    }

    private func handleRecognitionEvent(
        _ event: TranscriptionEvent,
        expectedPipelineID: UUID,
        expectedSource: RecordingAudioSource,
        sessionId: UUID,
        onEvent: @escaping EventHandler
    ) async {
        guard event.belongs(to: sessionId), state.belongs(to: sessionId) else { return }
        let isPending = pendingRecognitionStarts[expectedPipelineID]?.sessionId == sessionId
        let isCurrent = sourceRuntimes[expectedSource]?.recognition?.pipelineID == expectedPipelineID

        switch event {
        case .preview, .clearPreview, .previewTranslation:
            guard isPending || isCurrent else { return }
            await onEvent(event)
        case .finalized, .translation:
            // 引退した認識器の確定結果・翻訳は保持するが、preview世代は上のguardで分離する。
            await onEvent(event)
        case .failure:
            guard isPending || isCurrent else { return }
            await onEvent(event)
            await recognitionDidFail(
                event,
                expectedPipelineID: expectedPipelineID,
                expectedSource: expectedSource,
                sessionId: sessionId
            )
        }
    }

    /// start は成功したものの runtime へまだ attach されていない認識器を確定する。
    /// start 中の failure event はここで同期的に失敗へ変換し、壊れた認識器の swap を防ぐ。
    func consumePendingRecognitionStart(
        pipelineID: UUID,
        source: RecordingAudioSource,
        sessionId: UUID
    ) throws {
        let pending = try requirePendingRecognitionStart(
            pipelineID: pipelineID,
            source: source,
            sessionId: sessionId
        )
        pendingRecognitionStarts[pipelineID] = nil
        try throwPendingRecognitionFailureIfNeeded(pending)
    }

    func requirePendingRecognitionStartSucceeded(
        pipelineID: UUID,
        source: RecordingAudioSource,
        sessionId: UUID
    ) throws {
        let pending = try requirePendingRecognitionStart(
            pipelineID: pipelineID,
            source: source,
            sessionId: sessionId
        )
        try throwPendingRecognitionFailureIfNeeded(pending)
    }

    func discardPendingRecognitionStart(
        pipelineID: UUID,
        source: RecordingAudioSource,
        sessionId: UUID
    ) {
        guard let pending = pendingRecognitionStarts[pipelineID],
              pending.source == source,
              pending.sessionId == sessionId else { return }
        pendingRecognitionStarts[pipelineID] = nil
    }

    func recognitionDidFail(
        _ event: TranscriptionEvent,
        expectedPipelineID: UUID,
        expectedSource: RecordingAudioSource,
        sessionId: UUID
    ) async {
        guard case let .failure(eventSessionId, pipelineID, _, message) = event,
              eventSessionId == sessionId,
              pipelineID == expectedPipelineID else { return }

        if var pending = pendingRecognitionStarts[pipelineID],
           pending.source == expectedSource,
           pending.sessionId == sessionId {
            if pending.failureMessage == nil {
                pending.failureMessage = message
                pendingRecognitionStarts[pipelineID] = pending
            }
            return
        }

        guard case let .capturing(snapshot) = state,
              snapshot.sessionId == sessionId,
              let runtime = sourceRuntimes[expectedSource],
              runtime.recognition?.pipelineID == expectedPipelineID else { return }

        if snapshot.plan.finalMode == .batch {
            let runtimeID = runtime.id
            await runtime.pipeline.router.removeLiveConsumerAndWait()
            guard var currentRuntime = sourceRuntimes[expectedSource],
                  currentRuntime.id == runtimeID,
                  currentRuntime.recognition?.pipelineID == expectedPipelineID else { return }
            let failedRecognition = currentRuntime.recognition
            currentRuntime.recognition = nil
            sourceRuntimes[expectedSource] = currentRuntime
            // failureはrecognition自身のresultTaskから届くため、この場でcancel完了を待つと自己待機になる。
            if let failedRecognition {
                Task {
                    await failedRecognition.cancel()
                }
            }
            await onRuntimeFailure?(expectedSource, message, false)
        } else {
            await onRuntimeFailure?(expectedSource, message, true)
        }
    }

    func handleUnexpectedCaptureStop(
        source: RecordingAudioSource,
        runtimeID: UUID,
        sessionId: UUID,
        message: String
    ) async {
        guard case let .capturing(snapshot) = state,
              snapshot.sessionId == sessionId,
              sourceRuntimeGenerations[source] == runtimeID,
              sourceRuntimes[source]?.id == runtimeID else { return }

        resetAudioLevelProjection(for: source)
        await stopSource(source, expectedRuntimeID: runtimeID, finalMode: snapshot.plan.finalMode)
        guard sourceRuntimeGenerations[source] == runtimeID,
              sourceRuntimes[source] == nil else { return }
        try? await batchRecording?.endRangeForReconfiguration(source: source)
        guard case var .capturing(currentSnapshot) = state,
              currentSnapshot.sessionId == sessionId,
              sourceRuntimeGenerations[source] == runtimeID,
              sourceRuntimes[source] == nil else { return }
        currentSnapshot.enabledSources.remove(source)
        transition(to: .capturing(currentSnapshot))
        await onRuntimeFailure?(source, message, currentSnapshot.enabledSources.isEmpty)
    }

    func stopSource(
        _ source: RecordingAudioSource,
        expectedRuntimeID: UUID? = nil,
        finalMode: TranscriptionMode
    ) async {
        guard let runtime = sourceRuntimes[source],
              expectedRuntimeID == nil || runtime.id == expectedRuntimeID else { return }
        invalidateAudioLevelDelivery(for: source)
        sourceRuntimes[source] = nil
        try? await runtime.capture.stop()
        runtime.pipeline.router.removeAllConsumers()
        await runtime.pipeline.router.waitUntilIdle()
        if finalMode == .realtime {
            try? await runtime.recognition?.finish()
        } else {
            await runtime.recognition?.cancel()
        }
    }

    func cleanupActiveResources(
        cancelRecognition: Bool,
        deleteBatchRecording: Bool
    ) async {
        invalidateAllAudioLevelDeliveries()
        for source in RecordingSessionPlanner.sortedSources(sourceRuntimes.keys) {
            try? await sourceRuntimes[source]?.capture.stop()
        }
        for runtime in sourceRuntimes.values {
            runtime.pipeline.router.removeAllConsumers()
        }
        for runtime in sourceRuntimes.values {
            await runtime.pipeline.router.waitUntilIdle()
            if cancelRecognition {
                await runtime.recognition?.cancel()
            } else {
                try? await runtime.recognition?.finish()
            }
        }
        sourceRuntimes.removeAll()
        sourceRuntimeGenerations.removeAll()
        pendingRecognitionStarts.removeAll()
        if deleteBatchRecording {
            await batchRecording?.cancelPreservingAudio()
        }
        batchRecording = nil
    }

    func liveFailureHandler(
        source: RecordingAudioSource,
        pipelineID: UUID,
        sessionId: UUID
    ) -> AudioFrameRouter.LiveFailureHandler {
        { [weak self] in
            Task {
                await self?.liveConsumerDidFail(
                    source: source,
                    pipelineID: pipelineID,
                    sessionId: sessionId
                )
            }
        }
    }

    func liveConsumerDidFail(
        source: RecordingAudioSource,
        pipelineID: UUID,
        sessionId: UUID
    ) async {
        guard case let .capturing(snapshot) = state,
              snapshot.sessionId == sessionId,
              let runtime = sourceRuntimes[source],
              runtime.recognition?.pipelineID == pipelineID else { return }
        if snapshot.plan.finalMode == .batch {
            let runtimeID = runtime.id
            await runtime.recognition?.cancel()
            guard var currentRuntime = sourceRuntimes[source],
                  currentRuntime.id == runtimeID,
                  currentRuntime.recognition?.pipelineID == pipelineID else { return }
            currentRuntime.recognition = nil
            sourceRuntimes[source] = currentRuntime
            await onRuntimeFailure?(source, L10n.liveSubtitleConversionFailed, false)
        } else {
            await onRuntimeFailure?(source, L10n.liveSubtitleConversionFailed, true)
        }
    }

    func captureFailureHandler(
        source: RecordingAudioSource,
        runtimeID: UUID,
        sessionId: UUID
    ) -> AudioCaptureUnexpectedStopHandler {
        { [weak self] error in
            let fallbackMessage: String = switch source {
            case .microphone: L10n.microphoneCaptureStopped
            case .system: L10n.systemAudioCaptureStopped
            }
            let message = error?.localizedDescription ?? fallbackMessage
            Task {
                await self?.handleUnexpectedCaptureStop(
                    source: source,
                    runtimeID: runtimeID,
                    sessionId: sessionId,
                    message: message
                )
            }
        }
    }

    func captureWarningHandler(
        source: RecordingAudioSource,
        runtimeID: UUID,
        sessionId: UUID
    ) -> AudioCaptureWarningHandler {
        { [weak self] error in
            Task {
                await self?.handleCaptureWarning(
                    source: source,
                    runtimeID: runtimeID,
                    sessionId: sessionId,
                    message: error.localizedDescription
                )
            }
        }
    }

    private func handleCaptureWarning(
        source: RecordingAudioSource,
        runtimeID: UUID,
        sessionId: UUID,
        message: String
    ) async {
        guard case let .capturing(snapshot) = state,
              snapshot.sessionId == sessionId,
              sourceRuntimeGenerations[source] == runtimeID,
              sourceRuntimes[source]?.id == runtimeID else { return }
        await onRuntimeFailure?(source, message, false)
    }

    func beginSourceRuntimeGeneration(
        source: RecordingAudioSource,
        sessionId: UUID
    ) throws -> UUID {
        guard case let .capturing(snapshot) = state,
              snapshot.sessionId == sessionId else {
            throw RecordingSessionControllerError.sessionNotActive
        }
        invalidateAudioLevelDelivery(for: source)
        let runtimeID = UUID.v7()
        sourceRuntimeGenerations[source] = runtimeID
        return runtimeID
    }

    func requireCurrentSourceRuntimeGeneration(
        source: RecordingAudioSource,
        runtimeID: UUID,
        sessionId: UUID
    ) throws {
        guard case let .capturing(snapshot) = state,
              snapshot.sessionId == sessionId,
              sourceRuntimeGenerations[source] == runtimeID else {
            throw RecordingSessionControllerError.sessionNotActive
        }
    }

    func requireCurrentSourceRuntime(
        source: RecordingAudioSource,
        runtimeID: UUID,
        sessionId: UUID
    ) throws {
        try requireCurrentSourceRuntimeGeneration(
            source: source,
            runtimeID: runtimeID,
            sessionId: sessionId
        )
        guard sourceRuntimes[source]?.id == runtimeID else {
            throw RecordingSessionControllerError.sessionNotActive
        }
    }

    private func requirePendingRecognitionStart(
        pipelineID: UUID,
        source: RecordingAudioSource,
        sessionId: UUID
    ) throws -> PendingRecognitionStart {
        guard let pending = pendingRecognitionStarts[pipelineID],
              pending.source == source,
              pending.sessionId == sessionId else {
            throw RecordingSessionControllerError.sessionNotActive
        }
        return pending
    }

    private func throwPendingRecognitionFailureIfNeeded(
        _ pending: PendingRecognitionStart
    ) throws {
        if let failureMessage = pending.failureMessage {
            throw RecordingSessionControllerError.recognitionFailed(failureMessage)
        }
    }
}

package final class RecordingAudioLevelDeliveryGate: Sendable {
    private enum State: Equatable {
        case active
        case invalidated
        case superseded
    }

    private let state = OSAllocatedUnfairLock(initialState: State.active)

    package func invalidate() {
        state.withLock { state in
            guard state == .active else { return }
            state = .invalidated
        }
    }

    package func supersede() {
        state.withLock { $0 = .superseded }
    }

    @MainActor
    package func deliver(
        source: RecordingAudioSource,
        level: Double,
        handler: RecordingSessionController.AudioLevelHandler
    ) {
        guard state.withLock({ $0 == .active }) else { return }
        handler(source, level)
    }

    @MainActor
    package func deliverReset(
        source: RecordingAudioSource,
        handler: RecordingSessionController.AudioLevelHandler
    ) {
        guard state.withLock({ $0 == .invalidated }) else { return }
        handler(source, 0)
    }
}

private extension TranscriptionEvent {
    package func belongs(to sessionId: UUID) -> Bool {
        switch self {
        case let .preview(segment), let .finalized(segment):
            segment.sessionId == sessionId
        case let .clearPreview(eventSessionId, _),
             let .previewTranslation(eventSessionId, _, _),
             let .translation(eventSessionId, _, _),
             let .failure(eventSessionId, _, _, _):
            eventSessionId == sessionId
        }
    }
}

private extension RecordingSessionController.State {
    package func belongs(to sessionId: UUID) -> Bool {
        switch self {
        case .idle:
            false
        case let .prepared(snapshot), let .capturing(snapshot), let .stopping(snapshot):
            snapshot.sessionId == sessionId
        }
    }
}
