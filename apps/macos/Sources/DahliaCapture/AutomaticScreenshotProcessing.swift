@preconcurrency import CoreMedia
import CoreVideo
import DahliaFoundation
import Foundation
import os
@preconcurrency import ScreenCaptureKit

package enum ScreenshotError: LocalizedError {
    case encodingFailed
    case displayUnavailable
    case sourceUnavailable

    package var errorDescription: String? {
        switch self {
        case .encodingFailed:
            L10n.screenshotEncodingFailed
        case .displayUnavailable:
            L10n.screenshotDisplayUnavailable
        case .sourceUnavailable:
            L10n.screenshotSourceUnavailable
        }
    }
}

package struct AutomaticScreenshotCaptureRequest: Sendable {
    package let source: ScreenshotCaptureSource
    package var intervalSeconds: Int
    package var usesAdaptiveInterval: Bool
    package var changeThresholdRatio: Double
    package var detectsChangesInSharedContentOnly: Bool
    package var cropsToSharedContent: Bool
    package let persistence: any ScreenshotPersistenceSink
    package let onFailure: @MainActor @Sendable (Error) -> Void

    package init(
        source: ScreenshotCaptureSource,
        intervalSeconds: Int,
        usesAdaptiveInterval: Bool,
        changeThresholdRatio: Double,
        detectsChangesInSharedContentOnly: Bool,
        cropsToSharedContent: Bool,
        persistence: any ScreenshotPersistenceSink,
        onFailure: @escaping @MainActor @Sendable (Error) -> Void
    ) {
        self.source = source
        self.intervalSeconds = intervalSeconds
        self.usesAdaptiveInterval = usesAdaptiveInterval
        self.changeThresholdRatio = changeThresholdRatio
        self.detectsChangesInSharedContentOnly = detectsChangesInSharedContentOnly
        self.cropsToSharedContent = cropsToSharedContent
        self.persistence = persistence
        self.onFailure = onFailure
    }
}

package protocol AutomaticScreenshotCapturing: Sendable {
    func start(_ request: AutomaticScreenshotCaptureRequest) async
    func updateSettings(
        intervalSeconds: Int,
        usesAdaptiveInterval: Bool,
        changeThresholdRatio: Double,
        detectsChangesInSharedContentOnly: Bool,
        cropsToSharedContent: Bool
    ) async
    func stop() async
}

/// Serializes ordinary setting changes while allowing stop to invalidate and bypass
/// a slow ScreenCaptureKit start operation.
@MainActor
package final class AutomaticScreenshotCaptureControl {
    private let capture: any AutomaticScreenshotCapturing
    private var tailTask: Task<Void, Never>?
    private var stopGeneration: UInt64 = 0

    package init(capture: any AutomaticScreenshotCapturing) {
        self.capture = capture
    }

    @discardableResult
    package func enqueue(
        _ operation: @escaping @Sendable (any AutomaticScreenshotCapturing) async -> Void
    ) -> Task<Void, Never> {
        let operationGeneration = stopGeneration
        let previousTask = tailTask
        let capture = capture
        let task = Task { [weak self] in
            await previousTask?.value
            guard !Task.isCancelled,
                  let self,
                  self.stopGeneration == operationGeneration else { return }
            await operation(capture)
        }
        tailTask = task
        return task
    }

    @discardableResult
    package func stop() -> Task<Void, Never> {
        stopGeneration &+= 1
        tailTask?.cancel()
        let capture = capture
        let task = Task {
            await capture.stop()
        }
        tailTask = task
        return task
    }
}

package struct AutomaticScreenshotCaptureAttempt: Equatable, Sendable {
    package let generation: UInt64
    package let id: UInt64

    package init(generation: UInt64, id: UInt64) {
        self.generation = generation
        self.id = id
    }
}

package enum AutomaticScreenshotCaptureOutcome: Equatable, Sendable {
    case saved
    case skipped
    case discarded
    case failed
}

package struct AutomaticScreenshotCaptureLifecycle {
    private(set) var generation: UInt64 = 0
    private(set) var isActive = false
    private(set) var activeAttempt: AutomaticScreenshotCaptureAttempt?
    private var nextAttemptID: UInt64 = 0
    private var isCompletionInProgress = false

    package mutating func begin() -> UInt64? {
        guard !isActive, activeAttempt == nil else { return nil }
        generation &+= 1
        isActive = true
        isCompletionInProgress = false
        return generation
    }

    package mutating func beginReplacement() -> UInt64 {
        generation &+= 1
        isActive = true
        activeAttempt = nil
        isCompletionInProgress = false
        return generation
    }

    package mutating func stop() {
        generation &+= 1
        isActive = false
        activeAttempt = nil
        isCompletionInProgress = false
    }

    package func accepts(generation: UInt64) -> Bool {
        isActive && self.generation == generation
    }

    package mutating func beginAttempt(generation: UInt64) -> AutomaticScreenshotCaptureAttempt? {
        guard accepts(generation: generation), activeAttempt == nil else { return nil }
        nextAttemptID &+= 1
        let attempt = AutomaticScreenshotCaptureAttempt(generation: generation, id: nextAttemptID)
        activeAttempt = attempt
        isCompletionInProgress = false
        return attempt
    }

    package func accepts(attempt: AutomaticScreenshotCaptureAttempt) -> Bool {
        accepts(generation: attempt.generation)
            && activeAttempt == attempt
            && !isCompletionInProgress
    }

    package mutating func claimCompletion(attempt: AutomaticScreenshotCaptureAttempt) -> Bool {
        guard accepts(attempt: attempt) else { return false }
        isCompletionInProgress = true
        return true
    }

    package mutating func finishAttempt(_ attempt: AutomaticScreenshotCaptureAttempt) {
        guard activeAttempt == attempt else { return }
        activeAttempt = nil
        isCompletionInProgress = false
    }
}

package struct CopiedScreenshotFrame: Sendable {
    package let width: Int
    package let height: Int
    package let bytesPerRow: Int
    package let pixels: Data

    package func makeImage() -> CGImage? {
        guard let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.union(
                CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    package init(width: Int, height: Int, bytesPerRow: Int, pixels: Data) {
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
    }
}

package struct AutomaticScreenshotFrameMailbox: Sendable {
    package let stream: AsyncStream<CopiedScreenshotFrame>
    private let continuation: AsyncStream<CopiedScreenshotFrame>.Continuation

    package init() {
        let pair = AsyncStream.makeStream(
            of: CopiedScreenshotFrame.self,
            bufferingPolicy: .bufferingNewest(1)
        )
        stream = pair.stream
        continuation = pair.continuation
    }

    package func yield(_ frame: CopiedScreenshotFrame) {
        continuation.yield(frame)
    }

    package func finish() {
        continuation.finish()
    }
}

package struct AutomaticScreenshotProcessingState {
    package struct Operation {
        package let id: UInt64
        package let attempt: AutomaticScreenshotCaptureAttempt
        package let task: Task<Void, Never>

        package init(id: UInt64, attempt: AutomaticScreenshotCaptureAttempt, task: Task<Void, Never>) {
            self.id = id
            self.attempt = attempt
            self.task = task
        }
    }

    private(set) var operation: Operation?
    private var nextOperationID: UInt64 = 0

    package var isProcessing: Bool {
        operation != nil
    }

    package mutating func begin(
        attempt: AutomaticScreenshotCaptureAttempt,
        task: (UInt64) -> Task<Void, Never>
    ) {
        precondition(operation == nil)
        nextOperationID &+= 1
        let operationID = nextOperationID
        operation = Operation(
            id: operationID,
            attempt: attempt,
            task: task(operationID)
        )
    }

    package mutating func complete(
        operationID: UInt64,
        attempt: AutomaticScreenshotCaptureAttempt
    ) -> Bool {
        guard let operation,
              operation.id == operationID,
              operation.attempt == attempt else { return false }
        self.operation = nil
        return true
    }

    package mutating func take(
        matching attempt: AutomaticScreenshotCaptureAttempt? = nil
    ) -> Operation? {
        guard let operation,
              attempt == nil || operation.attempt == attempt else { return nil }
        self.operation = nil
        return operation
    }
}

enum ScreenshotCaptureMetrics {
    package static let signposter = OSSignposter(subsystem: "com.dahlia", category: "AutomaticScreenshot")

    package static func recordSlowStage(
        _ stage: ScreenshotCaptureDiagnostic.Stage,
        startedAt: ContinuousClock.Instant,
        report: @Sendable (ScreenshotCaptureDiagnostic) -> Void
    ) {
        let components = startedAt.duration(to: .now).components
        let milliseconds = Int(clamping: components.seconds * 1000)
            + Int(clamping: components.attoseconds / 1_000_000_000_000_000)
        report(.slowStage(stage, durationMilliseconds: milliseconds))
    }
}

struct EncodedScreenshotFrame: Sendable {
    package let data: Data
    package let mimeType: String

    package init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

package struct PreparedScreenshotFrame: Sendable {
    package let imageToEncode: CGImage
    package let fingerprint: ScreenshotFingerprint
    /// Whether the fingerprint covers a detected shared-content crop instead of the whole screen.
    package let fingerprintsSharedContent: Bool
    /// The whole captured screen, compared with recently saved screens.
    package let screenFingerprint: ScreenshotFingerprint

    /// The settle tracker decides when to capture from the whole screen. A detected crop is also compared with the
    /// last saved crop, so changes outside it, such as camera tiles, are not saved.
    package func shouldSave(
        after lastSavedFingerprint: ScreenshotFingerprint?,
        changeThresholdRatio: Double
    ) -> Bool {
        guard fingerprintsSharedContent, let lastSavedFingerprint else { return true }
        return ScreenshotChangeDetector.isSignificantlyDifferent(
            lastSavedFingerprint,
            fingerprint,
            changedPixelRatioThreshold: changeThresholdRatio
        )
    }

    package init(
        imageToEncode: CGImage,
        fingerprint: ScreenshotFingerprint,
        fingerprintsSharedContent: Bool,
        screenFingerprint: ScreenshotFingerprint
    ) {
        self.imageToEncode = imageToEncode
        self.fingerprint = fingerprint
        self.fingerprintsSharedContent = fingerprintsSharedContent
        self.screenFingerprint = screenFingerprint
    }
}

package actor AutomaticScreenshotFrameProcessor {
    private static let maximumSharedContentEdgeDriftRatio: CGFloat = 0.02

    private let reportDiagnostic: @Sendable (ScreenshotCaptureDiagnostic) -> Void
    private let detectSharedContentRegion: @Sendable (CGImage) async -> CGRect?
    private var stableSharedContentRegion: CGRect?
    private var stableSharedContentImageSize: CGSize?
    private var didMissPreviousSharedContentDetection = false
    private var sharedContentRegionGeneration: UInt64 = 0

    package init(
        reportDiagnostic: @escaping @Sendable (ScreenshotCaptureDiagnostic) -> Void = { _ in },
        detectSharedContentRegion: @escaping @Sendable (CGImage) async -> CGRect? = {
            await ScreenshotSharedContentRegionDetector.region(in: $0)
        }
    ) {
        self.reportDiagnostic = reportDiagnostic
        self.detectSharedContentRegion = detectSharedContentRegion
    }

    package func prepare(
        _ image: CGImage,
        detectsChangesInSharedContentOnly: Bool,
        cropsToSharedContent: Bool
    ) async -> PreparedScreenshotFrame? {
        guard !Task.isCancelled else { return nil }
        let sharedContentImage: CGImage?
        if detectsChangesInSharedContentOnly || cropsToSharedContent {
            let generation = sharedContentRegionGeneration
            let state = ScreenshotCaptureMetrics.signposter.beginInterval("SharedContentRegion")
            let detectedRegion = await detectSharedContentRegion(image)
            ScreenshotCaptureMetrics.signposter.endInterval("SharedContentRegion", state)
            guard !Task.isCancelled,
                  generation == sharedContentRegionGeneration else { return nil }
            let region = stabilizedSharedContentRegion(
                detectedRegion,
                imageSize: CGSize(width: image.width, height: image.height)
            )
            sharedContentImage = region.flatMap { image.cropping(to: $0) }
        } else {
            resetSharedContentRegion()
            sharedContentImage = nil
        }
        guard !Task.isCancelled else { return nil }

        let selectedImages = Self.selectedImages(
            fullImage: image,
            sharedContentImage: sharedContentImage,
            detectsChangesInSharedContentOnly: detectsChangesInSharedContentOnly,
            cropsToSharedContent: cropsToSharedContent
        )
        let fingerprintsSharedContent = detectsChangesInSharedContentOnly && sharedContentImage != nil
        let startedAt = ContinuousClock.now
        let state = ScreenshotCaptureMetrics.signposter.beginInterval("Fingerprint")
        let fingerprint = ScreenshotChangeDetector.fingerprint(for: selectedImages.fingerprint)
        let screenFingerprint = fingerprintsSharedContent ? ScreenshotChangeDetector.fingerprint(for: image) : fingerprint
        ScreenshotCaptureMetrics.signposter.endInterval("Fingerprint", state)
        ScreenshotCaptureMetrics.recordSlowStage(.fingerprint, startedAt: startedAt, report: reportDiagnostic)
        guard !Task.isCancelled, let fingerprint, let screenFingerprint else { return nil }
        return PreparedScreenshotFrame(
            imageToEncode: selectedImages.encoding,
            fingerprint: fingerprint,
            fingerprintsSharedContent: fingerprintsSharedContent,
            screenFingerprint: screenFingerprint
        )
    }

    package func resetSharedContentRegion() {
        sharedContentRegionGeneration &+= 1
        stableSharedContentRegion = nil
        stableSharedContentImageSize = nil
        didMissPreviousSharedContentDetection = false
    }

    package func stabilizedSharedContentRegion(
        _ detectedRegion: CGRect?,
        imageSize: CGSize
    ) -> CGRect? {
        guard let detectedRegion else {
            guard stableSharedContentImageSize == imageSize,
                  !didMissPreviousSharedContentDetection,
                  let stableSharedContentRegion else {
                resetSharedContentRegion()
                return nil
            }
            didMissPreviousSharedContentDetection = true
            return stableSharedContentRegion
        }

        let region: CGRect = if stableSharedContentImageSize == imageSize,
                                let stableSharedContentRegion,
                                Self.isNearby(detectedRegion, stableSharedContentRegion, imageSize: imageSize) {
            stableSharedContentRegion
        } else {
            detectedRegion
        }
        stableSharedContentRegion = region
        stableSharedContentImageSize = imageSize
        didMissPreviousSharedContentDetection = false
        return region
    }

    private static func isNearby(
        _ lhs: CGRect,
        _ rhs: CGRect,
        imageSize: CGSize
    ) -> Bool {
        let horizontalTolerance = imageSize.width * maximumSharedContentEdgeDriftRatio
        let verticalTolerance = imageSize.height * maximumSharedContentEdgeDriftRatio
        return abs(lhs.minX - rhs.minX) <= horizontalTolerance
            && abs(lhs.maxX - rhs.maxX) <= horizontalTolerance
            && abs(lhs.minY - rhs.minY) <= verticalTolerance
            && abs(lhs.maxY - rhs.maxY) <= verticalTolerance
    }

    package static func selectedImages(
        fullImage: CGImage,
        sharedContentImage: CGImage?,
        detectsChangesInSharedContentOnly: Bool,
        cropsToSharedContent: Bool
    ) -> (fingerprint: CGImage, encoding: CGImage) {
        let detectedOrFullImage = sharedContentImage ?? fullImage
        return (
            fingerprint: detectsChangesInSharedContentOnly ? detectedOrFullImage : fullImage,
            encoding: cropsToSharedContent ? detectedOrFullImage : fullImage
        )
    }

    /// Runs off this actor so that encoding a saved frame never delays preparing the next capture.
    @concurrent nonisolated static func encode(
        _ image: CGImage,
        reportDiagnostic: @Sendable (ScreenshotCaptureDiagnostic) -> Void = { _ in }
    ) async -> EncodedScreenshotFrame? {
        guard !Task.isCancelled else { return nil }
        let startedAt = ContinuousClock.now
        let state = ScreenshotCaptureMetrics.signposter.beginInterval("Encode")
        let data = ImageEncoder.encode(downscaledForSaving(image))
        let mimeType = data.flatMap { ImageEncoder.mimeType(for: $0) }
        ScreenshotCaptureMetrics.signposter.endInterval("Encode", state)
        ScreenshotCaptureMetrics.recordSlowStage(.encoding, startedAt: startedAt, report: reportDiagnostic)
        guard !Task.isCancelled, let data, let mimeType else { return nil }
        return EncodedScreenshotFrame(data: data, mimeType: mimeType)
    }

    /// Scales the saved image, after any shared-content crop, to `ImageEncoder.screenshotMaximumLongEdge`.
    package static func downscaledForSaving(_ image: CGImage) -> CGImage {
        let longEdge = max(image.width, image.height)
        guard longEdge > ImageEncoder.screenshotMaximumLongEdge else { return image }
        let scale = Double(ImageEncoder.screenshotMaximumLongEdge) / Double(longEdge)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
              ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }
}

// Watches a low-resolution ScreenCaptureKit stream for settled changes, or for changes at a fixed interval,
// captures full-resolution screenshots only for those changes, and keeps image-sized work off MainActor.
// Only capturing and deciding on a frame is exclusive; saved frames are encoded and persisted in capture order
// behind it, so the next change can be captured while the previous one is still being saved.
