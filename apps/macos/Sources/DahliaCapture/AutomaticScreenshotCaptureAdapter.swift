@preconcurrency import CoreMedia
import CoreVideo
import DahliaFoundation
import Foundation
import os
@preconcurrency import ScreenCaptureKit

struct AutomaticScreenshotFrameQueue: Sendable {
    package let sampleHandlerQueue = DispatchQueue(
        label: "com.dahlia.automatic-screenshot",
        qos: .utility
    )

    package func drain() async {
        await withCheckedContinuation { continuation in
            sampleHandlerQueue.async {
                continuation.resume()
            }
        }
    }
}

/// ScreenCaptureKit invokes this adapter only on its serial frame queue.
final class AutomaticScreenshotStreamAdapter: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    package typealias StopHandler = @Sendable (AutomaticScreenshotCaptureAttempt, Error) -> Void

    private let attempt: AutomaticScreenshotCaptureAttempt
    private let frameMailbox: AutomaticScreenshotFrameMailbox
    private let onStopped: StopHandler
    private let isAcceptingFrames = OSAllocatedUnfairLock(initialState: true)

    package init(
        attempt: AutomaticScreenshotCaptureAttempt,
        frameMailbox: AutomaticScreenshotFrameMailbox,
        onStopped: @escaping StopHandler
    ) {
        self.attempt = attempt
        self.frameMailbox = frameMailbox
        self.onStopped = onStopped
    }

    package func deactivate() {
        let shouldFinish = isAcceptingFrames.withLock { isAccepting in
            defer { isAccepting = false }
            return isAccepting
        }
        if shouldFinish {
            frameMailbox.finish()
        }
    }

    package func stream(
        _: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen,
              isAcceptingFrames.withLock({ $0 }),
              Self.isCompleteFrame(sampleBuffer) else { return }
        let copyState = ScreenshotCaptureMetrics.signposter.beginInterval("Copy frame")
        let frame = Self.copyFrame(sampleBuffer)
        ScreenshotCaptureMetrics.signposter.endInterval("Copy frame", copyState)
        guard let frame else { return }
        frameMailbox.yield(frame)
    }

    package func stream(_: SCStream, didStopWithError error: Error) {
        deactivate()
        onStopped(attempt, error)
    }

    private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ) as? [[SCStreamFrameInfo: Any]],
            let statusRawValue = attachments.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: statusRawValue) else { return false }
        return status == .complete
    }

    private static func copyFrame(_ sampleBuffer: CMSampleBuffer) -> CopiedScreenshotFrame? {
        guard let pixelBuffer = sampleBuffer.imageBuffer,
              CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }

        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        return CopiedScreenshotFrame(
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: height,
            bytesPerRow: bytesPerRow,
            pixels: Data(bytes: baseAddress, count: bytesPerRow * height)
        )
    }
}
