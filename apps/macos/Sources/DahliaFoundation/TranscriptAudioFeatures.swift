import Foundation

/// A compact, best-effort summary of the audio associated with one transcript segment.
package struct TranscriptAudioFeatures: Equatable, Sendable {
    package static let currentVersion = 1

    package let version: Int
    package let activeRmsDecibels: Double?
    package let medianPitchHertz: Double?
    /// Fraction of analysis frames whose RMS passed the version 1 activity gate.
    package let voicedFrameRatio: Double
    package let pitchSpreadHertz: Double?

    package init(
        version: Int = currentVersion,
        activeRmsDecibels: Double?,
        medianPitchHertz: Double?,
        voicedFrameRatio: Double,
        pitchSpreadHertz: Double?
    ) {
        self.version = version
        self.activeRmsDecibels = activeRmsDecibels
        self.medianPitchHertz = medianPitchHertz
        self.voicedFrameRatio = voicedFrameRatio
        self.pitchSpreadHertz = pitchSpreadHertz
    }
}
