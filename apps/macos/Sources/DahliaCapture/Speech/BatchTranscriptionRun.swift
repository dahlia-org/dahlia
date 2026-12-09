import DahliaFoundation
import Foundation

package struct BatchTranscriptionRun: Sendable {
    package let slices: [BatchSpeechAudioSlice]
    package let sliceFileIndices: [Int]
    package let localeIdentifier: String
    package let source: RecordingAudioSource
    package let recordingSessionId: UUID
    package let recordingStartTime: Date
    package let sessionOffsetSeconds: TimeInterval
    package let fileIndices: [Int]
    package init(
        slices: [BatchSpeechAudioSlice],
        sliceFileIndices: [Int],
        localeIdentifier: String,
        source: RecordingAudioSource,
        recordingSessionId: UUID,
        recordingStartTime: Date,
        sessionOffsetSeconds: TimeInterval,
        fileIndices: [Int]
    ) {
        self.slices = slices
        self.sliceFileIndices = sliceFileIndices
        self.localeIdentifier = localeIdentifier
        self.source = source
        self.recordingSessionId = recordingSessionId
        self.recordingStartTime = recordingStartTime
        self.sessionOffsetSeconds = sessionOffsetSeconds
        self.fileIndices = fileIndices
    }

}
