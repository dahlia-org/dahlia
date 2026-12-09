import DahliaFoundation
import Foundation

package struct BatchTranscriptionAudioRange: Sendable {
    package let startFrame: Int64
    package let frameCount: Int64
    package let sessionOffsetSeconds: TimeInterval
    package let recordedLocaleIdentifiers: [String]
    package init(startFrame: Int64, frameCount: Int64, sessionOffsetSeconds: TimeInterval, recordedLocaleIdentifiers: [String]) {
        self.startFrame = startFrame
        self.frameCount = frameCount
        self.sessionOffsetSeconds = sessionOffsetSeconds
        self.recordedLocaleIdentifiers = recordedLocaleIdentifiers
    }

}
