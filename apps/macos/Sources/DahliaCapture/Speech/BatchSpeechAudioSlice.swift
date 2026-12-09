import DahliaFoundation
import Foundation

/// A frame range in one immutable CAF used as part of a logical batch-recognition run.
package struct BatchSpeechAudioSlice: Sendable {
    package let audioURL: URL
    package let startFrame: Int64
    package let frameCount: Int64
    package init(audioURL: URL, startFrame: Int64, frameCount: Int64) {
        self.audioURL = audioURL
        self.startFrame = startFrame
        self.frameCount = frameCount
    }

}
