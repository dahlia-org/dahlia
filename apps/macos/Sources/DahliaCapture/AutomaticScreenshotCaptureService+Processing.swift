@preconcurrency import CoreMedia
import CoreVideo
import DahliaFoundation
import Foundation
import os
@preconcurrency import ScreenCaptureKit

extension AutomaticScreenshotCaptureService {
    func receive(
        _ frame: CopiedScreenshotFrame,
        attempt: AutomaticScreenshotCaptureAttempt
    ) {
        guard lifecycle.accepts(attempt: attempt),
              let request = desiredRequest,
              let image = frame.makeImage(),
              let fingerprint = ScreenshotChangeDetector.fingerprint(for: image) else { return }
        let now = ContinuousClock.now
        settleTracker.ingest(fingerprint, at: now, changeThresholdRatio: request.changeThresholdRatio)
        scheduleSettleCheck(after: now, attempt: attempt)
        evaluateCapture(attempt: attempt)
    }

    func scheduleSettleCheck(
        after now: ContinuousClock.Instant,
        attempt: AutomaticScreenshotCaptureAttempt
    ) {
        settleCheckTask?.cancel()
        settleCheckTask = nil
        guard let request = desiredRequest else { return }
        // ScreenCaptureKit can stop delivering frames while the display is idle, so a timer observes the settle
        // or the fixed interval, and the end of a failed-capture backoff.
        let checkDeadline = settleTracker.checkDeadline(
            after: now,
            interval: .seconds(request.intervalSeconds),
            isAdaptive: request.usesAdaptiveInterval
        )
        let retryDeadline = failedCaptureRetryNotBefore.flatMap { $0 > now ? $0 : nil }
        guard let deadline = [checkDeadline, retryDeadline].compactMap(\.self).max()
        else { return }
        settleCheckTask = Task(priority: .utility) { [weak self] in
            do {
                try await Task.sleep(until: deadline, clock: .continuous)
            } catch {
                return
            }
            await self?.settleCheckDidFire(attempt: attempt)
        }
    }

    /// An idle display may deliver no frame to schedule the next deadline, such as the interval that a gradual change
    /// waits for after an earlier settle deadline, so the timer schedules it before evaluating.
    private func settleCheckDidFire(attempt: AutomaticScreenshotCaptureAttempt) {
        scheduleSettleCheck(after: .now, attempt: attempt)
        evaluateCapture(attempt: attempt)
    }

    func evaluateCapture(attempt: AutomaticScreenshotCaptureAttempt) {
        // A restarting stream already owns the attempt but has no capture yet; processing would only discard and
        // re-evaluate in a loop, so its first frame triggers the check instead.
        guard lifecycle.accepts(attempt: attempt),
              activeCapture?.attempt == attempt,
              !processingState.isProcessing,
              pendingSaveCount < Self.maximumPendingSaveCount,
              let request = desiredRequest else { return }
        let now = ContinuousClock.now
        if let failedCaptureRetryNotBefore {
            guard now >= failedCaptureRetryNotBefore else { return }
            self.failedCaptureRetryNotBefore = nil
        }
        guard settleTracker.shouldCapture(
            at: now,
            interval: .seconds(request.intervalSeconds),
            isAdaptive: request.usesAdaptiveInterval,
            changeThresholdRatio: request.changeThresholdRatio
        ) else { return }
        startProcessing(
            attempt: attempt,
            reference: settleTracker.captureReference(at: now, isAdaptive: request.usesAdaptiveInterval)
        )
    }

    private func startProcessing(
        attempt: AutomaticScreenshotCaptureAttempt,
        reference: ScreenshotSettleTracker.CaptureReference
    ) {
        processingState.begin(attempt: attempt) { [weak self] operationID in
            Task(priority: .utility) {
                guard let outcome = await self?.process(
                    attempt: attempt,
                    reference: reference
                ) else { return }
                await self?.finishProcessing(
                    operationID: operationID,
                    attempt: attempt,
                    outcome: outcome
                )
            }
        }
    }

    /// Captures and decides on one frame, then hands a saved frame to `enqueueSave`.
    private func process(
        attempt: AutomaticScreenshotCaptureAttempt,
        reference: ScreenshotSettleTracker.CaptureReference
    ) async -> AutomaticScreenshotCaptureOutcome {
        guard lifecycle.accepts(attempt: attempt),
              let request = desiredRequest,
              let activeCapture,
              activeCapture.attempt == attempt else { return .discarded }
        let capturedAt = Date.now
        let image: CGImage
        let captureState = ScreenshotCaptureMetrics.signposter.beginInterval("Capture")
        do {
            image = try await Self.captureScreenshot(filter: activeCapture.filter)
            ScreenshotCaptureMetrics.signposter.endInterval("Capture", captureState)
        } catch {
            ScreenshotCaptureMetrics.signposter.endInterval("Capture", captureState)
            guard !Task.isCancelled,
                  lifecycle.accepts(attempt: attempt) else { return .discarded }
            await request.onFailure(error)
            return .failed
        }
        let preparedFrame = await frameProcessor.prepare(
            image,
            detectsChangesInSharedContentOnly: request.detectsChangesInSharedContentOnly,
            cropsToSharedContent: request.cropsToSharedContent
        )
        // Only a capture its attempt still accepts may commit: a replacement start resets the tracker, and a stream
        // restart that took this operation leaves the change pending. Nothing suspends from here to the hand-off,
        // so the next evaluation always sees this decision.
        guard let preparedFrame,
              !Task.isCancelled,
              lifecycle.accepts(attempt: attempt),
              processingScopeMatches(request) else { return .discarded }

        settleTracker.commit(reference)
        // A screen shown again, such as a slide revisited after others, is saved only once.
        guard !settleTracker.matchesSavedScreen(
            preparedFrame.screenFingerprint,
            reference: reference,
            changeThresholdRatio: request.changeThresholdRatio
        ) else { return .skipped }
        guard preparedFrame.shouldSave(
            after: lastSavedCropFingerprint,
            changeThresholdRatio: request.changeThresholdRatio
        ) else { return .skipped }
        settleTracker.rememberSavedScreen(preparedFrame.screenFingerprint)
        if preparedFrame.fingerprintsSharedContent {
            lastSavedCropFingerprint = preparedFrame.fingerprint
        }
        enqueueSave(
            preparedFrame.imageToEncode,
            cropRect: preparedFrame.cropRect,
            capturedAt: capturedAt,
            request: request,
            generation: attempt.generation
        )
        return .saved
    }

    private func finishProcessing(
        operationID: UInt64,
        attempt: AutomaticScreenshotCaptureAttempt,
        outcome: AutomaticScreenshotCaptureOutcome
    ) {
        if outcome == .failed {
            delayAfterFailure(generation: attempt.generation)
        }
        guard processingState.complete(
            operationID: operationID,
            attempt: attempt
        ) else { return }
        // Changes that settled while processing may have no frame or timer left to observe them.
        evaluateCapture(attempt: attempt)
    }

    /// Saves run in capture order and outlive a stream restart, because the captured image no longer needs the stream.
    private func enqueueSave(
        _ image: CGImage,
        cropRect: ScreenshotCropRect?,
        capturedAt: Date,
        request: AutomaticScreenshotCaptureRequest,
        generation: UInt64
    ) {
        pendingSaveCount += 1
        let previousTask = saveTask
        saveTask = Task(priority: .utility) { [weak self] in
            await previousTask?.value
            guard let outcome = await self?.save(
                image,
                cropRect: cropRect,
                capturedAt: capturedAt,
                request: request,
                generation: generation
            ) else { return }
            await self?.finishSave(outcome: outcome, generation: generation)
        }
    }

    func save(
        _ image: CGImage,
        cropRect: ScreenshotCropRect? = nil,
        capturedAt: Date,
        request: AutomaticScreenshotCaptureRequest,
        generation: UInt64
    ) async -> AutomaticScreenshotCaptureOutcome {
        guard !Task.isCancelled,
              lifecycle.accepts(generation: generation) else { return .discarded }
        guard let encoded = await AutomaticScreenshotFrameProcessor.encode(image, reportDiagnostic: reportDiagnostic) else {
            guard !Task.isCancelled,
                  lifecycle.accepts(generation: generation) else { return .discarded }
            await request.onFailure(ScreenshotError.encodingFailed)
            return .failed
        }
        guard !Task.isCancelled,
              lifecycle.accepts(generation: generation) else { return .discarded }

        let persistenceStartedAt = ContinuousClock.now
        let persistenceState = ScreenshotCaptureMetrics.signposter.beginInterval("Persist")
        let onPersisted: ScreenshotPersistedHandler
        do {
            onPersisted = try await request.persistence.persist(
                capturedAt: capturedAt,
                encodedData: encoded.data,
                mimeType: encoded.mimeType,
                cropRect: cropRect
            )
        } catch {
            ScreenshotCaptureMetrics.signposter.endInterval("Persist", persistenceState)
            ScreenshotCaptureMetrics.recordSlowStage(.persistence, startedAt: persistenceStartedAt, report: reportDiagnostic)
            guard !Task.isCancelled,
                  lifecycle.accepts(generation: generation) else { return .discarded }
            await request.onFailure(error)
            return .failed
        }
        ScreenshotCaptureMetrics.signposter.endInterval("Persist", persistenceState)
        ScreenshotCaptureMetrics.recordSlowStage(.persistence, startedAt: persistenceStartedAt, report: reportDiagnostic)

        // The record is durable from here, so later cancellation still reports it as saved.
        guard !Task.isCancelled,
              lifecycle.accepts(generation: generation) else { return .saved }
        await onPersisted()
        return .saved
    }

    private func finishSave(
        outcome: AutomaticScreenshotCaptureOutcome,
        generation: UInt64
    ) {
        pendingSaveCount -= 1
        // A save is discarded only after its generation ended.
        guard lifecycle.accepts(generation: generation) else { return }
        if outcome == .failed {
            // The references already moved past this frame, so capture the screen again after the backoff.
            settleTracker.forgetReferences()
            lastSavedCropFingerprint = nil
            delayAfterFailure(generation: generation)
        }
        // A capture held back by the pending-save limit may have no frame or timer left to observe it.
        if let attempt = lifecycle.activeAttempt {
            evaluateCapture(attempt: attempt)
        }
    }

    private func delayAfterFailure(generation: UInt64) {
        guard lifecycle.accepts(generation: generation),
              let request = desiredRequest else { return }
        let now = ContinuousClock.now
        failedCaptureRetryNotBefore = now + .seconds(request.intervalSeconds)
        if let attempt = lifecycle.activeAttempt {
            scheduleSettleCheck(after: now, attempt: attempt)
        }
    }

}
