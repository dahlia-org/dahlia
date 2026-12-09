@preconcurrency import CoreMedia
import CoreVideo
import DahliaFoundation
import Foundation
import os
@preconcurrency import ScreenCaptureKit

package actor AutomaticScreenshotCaptureService: AutomaticScreenshotCapturing {
    /// Each pending save holds a full-resolution image, so one may encode while one more waits behind it.
    static let maximumPendingSaveCount = 2

    struct ActiveCapture {
        package let attempt: AutomaticScreenshotCaptureAttempt
        package let stream: SCStream
        package let filter: SCContentFilter
        package let adapter: AutomaticScreenshotStreamAdapter
        package let frameConsumerTask: Task<Void, Never>

        package init(
            attempt: AutomaticScreenshotCaptureAttempt,
            stream: SCStream,
            filter: SCContentFilter,
            adapter: AutomaticScreenshotStreamAdapter,
            frameConsumerTask: Task<Void, Never>
        ) {
            self.attempt = attempt
            self.stream = stream
            self.filter = filter
            self.adapter = adapter
            self.frameConsumerTask = frameConsumerTask
        }
    }

    var lifecycle = AutomaticScreenshotCaptureLifecycle()
    let reportDiagnostic: @Sendable (ScreenshotCaptureDiagnostic) -> Void
    let frameProcessor: AutomaticScreenshotFrameProcessor

    package init(reportDiagnostic: @escaping @Sendable (ScreenshotCaptureDiagnostic) -> Void = { _ in }) {
        self.reportDiagnostic = reportDiagnostic
        frameProcessor = AutomaticScreenshotFrameProcessor(reportDiagnostic: reportDiagnostic)
    }

    private let frameQueue = AutomaticScreenshotFrameQueue()
    var desiredRequest: AutomaticScreenshotCaptureRequest?
    var activeCapture: ActiveCapture?
    var processingState = AutomaticScreenshotProcessingState()
    var saveTask: Task<Void, Never>?
    var pendingSaveCount = 0
    /// The last saved shared-content crop. A whole-screen fallback never becomes this baseline.
    var lastSavedCropFingerprint: ScreenshotFingerprint?
    var settleTracker = ScreenshotSettleTracker()
    var settleCheckTask: Task<Void, Never>?
    var failedCaptureRetryNotBefore: ContinuousClock.Instant?
    private var retryTask: Task<Void, Never>?

    package func start(_ request: AutomaticScreenshotCaptureRequest) async {
        desiredRequest = Self.normalized(request)
        retryTask?.cancel()
        retryTask = nil
        let generation = lifecycle.beginReplacement()
        await stopCaptureAndProcessing()
        guard lifecycle.accepts(generation: generation) else { return }
        lastSavedCropFingerprint = nil
        settleTracker = ScreenshotSettleTracker()
        failedCaptureRetryNotBefore = nil
        await startStream(generation: generation)
    }

    package func updateSettings(
        intervalSeconds: Int,
        usesAdaptiveInterval: Bool,
        changeThresholdRatio: Double,
        detectsChangesInSharedContentOnly: Bool,
        cropsToSharedContent: Bool
    ) async {
        guard var request = desiredRequest else { return }
        let detectionScopeChanged = request.detectsChangesInSharedContentOnly != detectsChangesInSharedContentOnly
        let sharedContentSettingsChanged = detectionScopeChanged || request.cropsToSharedContent != cropsToSharedContent
        request.intervalSeconds = intervalSeconds
        request.usesAdaptiveInterval = usesAdaptiveInterval
        request.changeThresholdRatio = changeThresholdRatio
        request.detectsChangesInSharedContentOnly = detectsChangesInSharedContentOnly
        request.cropsToSharedContent = cropsToSharedContent
        desiredRequest = Self.normalized(request)
        if detectionScopeChanged {
            lastSavedCropFingerprint = nil
        }
        if sharedContentSettingsChanged {
            await frameProcessor.resetSharedContentRegion()
        }
        // The pending timer and decision follow these settings, and an idle display may deliver no frame to apply them.
        if let attempt = activeCapture?.attempt {
            scheduleSettleCheck(after: .now, attempt: attempt)
            evaluateCapture(attempt: attempt)
        }
    }

    package func stop() async {
        desiredRequest = nil
        retryTask?.cancel()
        retryTask = nil
        lifecycle.stop()
        await stopCaptureAndProcessing()
    }

    private func stopCaptureAndProcessing() async {
        settleCheckTask?.cancel()
        settleCheckTask = nil
        let processingOperation = processingState.take()
        processingOperation?.task.cancel()
        await stopActiveCapture()
        await processingOperation?.task.value
        // The lifecycle no longer accepts this generation, so no new save is queued and earlier queued saves
        // discard themselves; awaiting the tail drains them all.
        saveTask?.cancel()
        await saveTask?.value
        await frameProcessor.resetSharedContentRegion()
    }

    private func startStream(generation: UInt64) async {
        guard let request = desiredRequest,
              let attempt = lifecycle.beginAttempt(generation: generation) else { return }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: false
            )
            guard lifecycle.accepts(attempt: attempt) else { return }
            let filter = try Self.contentFilter(source: request.source, content: content)
            let frameMailbox = AutomaticScreenshotFrameMailbox()
            let adapter = AutomaticScreenshotStreamAdapter(
                attempt: attempt,
                frameMailbox: frameMailbox,
                onStopped: { [weak self] attempt, error in
                    Task {
                        await self?.handleRuntimeFailure(error, attempt: attempt)
                    }
                }
            )
            let stream = SCStream(
                filter: filter,
                configuration: Self.detectionStreamConfiguration(filter: filter),
                delegate: adapter
            )
            try stream.addStreamOutput(
                adapter,
                type: .screen,
                sampleHandlerQueue: frameQueue.sampleHandlerQueue
            )
            guard lifecycle.accepts(attempt: attempt) else {
                adapter.deactivate()
                return
            }
            let frameConsumerTask = Task(priority: .utility) { [weak self] in
                for await frame in frameMailbox.stream {
                    guard !Task.isCancelled else { break }
                    await self?.receive(frame, attempt: attempt)
                }
            }
            activeCapture = ActiveCapture(
                attempt: attempt,
                stream: stream,
                filter: filter,
                adapter: adapter,
                frameConsumerTask: frameConsumerTask
            )
            try await stream.startCapture()
        } catch {
            await handleRuntimeFailure(error, attempt: attempt)
        }
    }

    private func stopActiveCapture() async {
        guard let activeCapture else { return }
        self.activeCapture = nil
        lifecycle.finishAttempt(activeCapture.attempt)
        await stopCaptureResources(activeCapture)
    }

    private func stopCaptureResources(_ capture: ActiveCapture) async {
        capture.adapter.deactivate()
        capture.frameConsumerTask.cancel()
        try? await capture.stream.stopCapture()
        await frameQueue.drain()
        await capture.frameConsumerTask.value
    }

    private func takeActiveCapture(matching attempt: AutomaticScreenshotCaptureAttempt) -> ActiveCapture? {
        guard let activeCapture, activeCapture.attempt == attempt else { return nil }
        self.activeCapture = nil
        activeCapture.adapter.deactivate()
        activeCapture.frameConsumerTask.cancel()
        return activeCapture
    }

    private func handleRuntimeFailure(
        _ error: Error,
        attempt: AutomaticScreenshotCaptureAttempt
    ) async {
        guard let request = desiredRequest,
              lifecycle.claimCompletion(attempt: attempt) else { return }
        let capture = takeActiveCapture(matching: attempt)
        let processingOperation = processingState.take(matching: attempt)
        processingOperation?.task.cancel()
        if let capture {
            await stopCaptureResources(capture)
        }
        await processingOperation?.task.value
        lifecycle.finishAttempt(attempt)
        guard lifecycle.accepts(generation: attempt.generation),
              desiredRequest != nil else { return }
        await request.onFailure(error)
        guard lifecycle.accepts(generation: attempt.generation),
              desiredRequest != nil else { return }
        reportDiagnostic(.streamRestart)
        scheduleRetry(
            generation: attempt.generation,
            intervalSeconds: request.intervalSeconds
        )
    }

    private func scheduleRetry(generation: UInt64, intervalSeconds: Int) {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(1, intervalSeconds)))
            } catch {
                return
            }
            guard let self else { return }
            await self.retry(generation: generation)
        }
    }

    private func retry(generation: UInt64) async {
        guard lifecycle.accepts(generation: generation),
              lifecycle.activeAttempt == nil,
              desiredRequest != nil else { return }
        retryTask = nil
        await startStream(generation: generation)
    }

    func processingScopeMatches(_ request: AutomaticScreenshotCaptureRequest) -> Bool {
        guard let desiredRequest else { return false }
        return desiredRequest.detectsChangesInSharedContentOnly == request.detectsChangesInSharedContentOnly
            && desiredRequest.cropsToSharedContent == request.cropsToSharedContent
    }
}

extension AutomaticScreenshotCaptureService {
    private static func normalized(_ request: AutomaticScreenshotCaptureRequest) -> AutomaticScreenshotCaptureRequest {
        var request = request
        request.intervalSeconds = max(1, request.intervalSeconds)
        if !request.changeThresholdRatio.isFinite {
            request.changeThresholdRatio = 0.05
        } else {
            request.changeThresholdRatio = min(max(request.changeThresholdRatio, 0.01), 1)
        }
        return request
    }

    private static func contentFilter(
        source: ScreenshotCaptureSource,
        content: SCShareableContent
    ) throws -> SCContentFilter {
        switch source {
        case .none:
            throw ScreenshotError.sourceUnavailable
        case .entireDesktop:
            guard let display = content.displays.first else {
                throw ScreenshotError.displayUnavailable
            }
            return SCContentFilter(display: display, excludingWindows: [])
        case let .window(windowID):
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw ScreenshotError.sourceUnavailable
            }
            return SCContentFilter(desktopIndependentWindow: window)
        }
    }

    /// Change detection needs only a thumbnail; saved images come from `captureScreenshot(filter:)`.
    private static func detectionStreamConfiguration(filter: SCContentFilter) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        // Match the source aspect ratio; ScreenCaptureKit letterboxes rather than stretches.
        let size = filter.contentRect.size
        let scale = 320 / max(size.width, size.height, 1)
        configuration.width = max(1, Int((size.width * scale).rounded()))
        configuration.height = max(1, Int((size.height * scale).rounded()))
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 4)
        configuration.queueDepth = 3
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.scalesToFit = true
        configuration.preservesAspectRatio = true
        configuration.showsCursor = false
        configuration.capturesAudio = false
        return configuration
    }

    /// Captures at the content's current native pixel size, which follows window resizes.
    static func captureScreenshot(filter: SCContentFilter) async throws -> CGImage {
        let configuration = SCScreenshotConfiguration()
        configuration.showsCursor = false
        // The imported async overload returns Void, so bridge the completion handler directly.
        return try await withCheckedThrowingContinuation { continuation in
            SCScreenshotManager.captureScreenshot(
                contentFilter: filter,
                configuration: configuration
            ) { output, error in
                if let image = output?.sdrImage {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: error ?? ScreenshotError.sourceUnavailable)
                }
            }
        }
    }
}
