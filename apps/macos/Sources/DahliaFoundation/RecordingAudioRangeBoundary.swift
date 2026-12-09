import Foundation

package struct RecordingAudioRangeBoundary: Equatable {
    package let source: RecordingAudioSource
    package let segmentId: UUID
    package let frame: Int64
    package let sessionOffsetSeconds: TimeInterval
    package init(source: RecordingAudioSource, segmentId: UUID, frame: Int64, sessionOffsetSeconds: TimeInterval) {
        self.source = source
        self.segmentId = segmentId
        self.frame = frame
        self.sessionOffsetSeconds = sessionOffsetSeconds
    }

}
