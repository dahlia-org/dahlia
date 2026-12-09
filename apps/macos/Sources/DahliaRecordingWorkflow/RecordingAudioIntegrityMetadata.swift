import Foundation

package struct RecordingAudioIntegrityMetadata: Equatable, Sendable {
    package let frameCount: Int64
    package let sampleRate: Double
    package let channelCount: Int
    package let byteCount: Int64
    package let sha256: Data

    package init(frameCount: Int64, sampleRate: Double, channelCount: Int, byteCount: Int64, sha256: Data) {
        self.frameCount = frameCount
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.byteCount = byteCount
        self.sha256 = sha256
    }
}
