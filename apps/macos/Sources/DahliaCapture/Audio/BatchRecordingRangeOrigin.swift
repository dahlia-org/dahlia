import DahliaFoundation
import Foundation

/// CAFの先頭フレームが録音セッション内で始まった時刻。
package struct BatchRecordingRangeOrigin {
    package let source: RecordingAudioSource
    package let startFrame: Int64
    package let sessionRelativeOriginSeconds: TimeInterval
    package init(source: RecordingAudioSource, startFrame: Int64, sessionRelativeOriginSeconds: TimeInterval) {
        self.source = source
        self.startFrame = startFrame
        self.sessionRelativeOriginSeconds = sessionRelativeOriginSeconds
    }

}

package struct BatchRecordingConsumerAttachment {
    package let consumer: AudioFrameRouter.BatchConsumer
    package let origin: BatchRecordingRangeOrigin
    package init(consumer: @escaping AudioFrameRouter.BatchConsumer, origin: BatchRecordingRangeOrigin) {
        self.consumer = consumer
        self.origin = origin
    }

}
