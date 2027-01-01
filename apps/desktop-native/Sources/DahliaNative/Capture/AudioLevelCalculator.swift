@preconcurrency import AVFoundation

package enum AudioLevelCalculator {
    package static func rmsDecibels(rootMeanSquare: Double, floorDecibels: Double = -100) -> Double {
        guard rootMeanSquare.isFinite, rootMeanSquare > 0 else { return floorDecibels }
        return min(0, max(floorDecibels, 20 * log10(rootMeanSquare)))
    }

    package static func normalizedLevel(in buffer: AVAudioPCMBuffer) -> Double {
        normalizedLevels(in: buffer).max() ?? 0
    }

    package static func normalizedLevels(in buffer: AVAudioPCMBuffer) -> [Double] {
        rootMeanSquares(in: buffer).map { (rmsDecibels(rootMeanSquare: $0, floorDecibels: -60) + 60) / 60 }
    }

    static func rootMeanSquares(in buffer: AVAudioPCMBuffer) -> [Double] {
        let frames = 0..<Int(buffer.frameLength)
        let format = buffer.format
        let channelCount = Int(format.channelCount)
        guard !frames.isEmpty, channelCount > 0 else { return [] }

        let interleaved = format.isInterleaved
        switch format.commonFormat {
        case .pcmFormatFloat32:
            guard let channels = buffer.floatChannelData else { return [] }
            return calculateLevels(frames: frames, channelCount: channelCount) { channel, frame in
                let samples = interleaved ? channels[0] : channels[channel]
                let index = interleaved ? (frame * channelCount) + channel : frame
                return Double(samples[index])
            }
        case .pcmFormatInt16:
            guard let channels = buffer.int16ChannelData else { return [] }
            return calculateLevels(frames: frames, channelCount: channelCount) { channel, frame in
                let samples = interleaved ? channels[0] : channels[channel]
                let index = interleaved ? (frame * channelCount) + channel : frame
                return Double(samples[index]) / Double(Int16.max)
            }
        default:
            return []
        }
    }

    private static func calculateLevels(
        frames: Range<Int>,
        channelCount: Int,
        sample: (_ channel: Int, _ frame: Int) -> Double
    ) -> [Double] {
        (0 ..< channelCount).map { channel in
            var sumOfSquares = 0.0
            for frame in frames {
                let value = sample(channel, frame)
                sumOfSquares += value * value
            }

            return sqrt(sumOfSquares / Double(frames.count))
        }
    }
}
