@preconcurrency import AVFoundation
import Synchronization
import Testing
@testable import DahliaNative

private final class MeterReadings: Sendable {
    let values = Mutex<[InputLevel]>([])

    func waitForCount(_ count: Int) async throws {
        for _ in 0..<200 {
            if values.withLock({ $0.count >= count }) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Missing input level")
    }
}

@Test func meterTracksSilenceAndSoundThenDiscardsSamplesAfterCancellation() async throws {
    let readings = MeterReadings()
    let meter = InputLevelMeter(source: "system") { reading in
        readings.values.withLock { $0.append(reading) }
    }
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
    func sample(_ amplitude: Float) throws -> AVAudioPCMBuffer {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        buffer.frameLength = 480
        let channels = try #require(buffer.floatChannelData)
        channels[0].update(repeating: 0, count: 480)
        channels[1].update(repeating: amplitude, count: 480)
        return buffer
    }
    meter.submit(try sample(0))
    try await readings.waitForCount(1)
    meter.submit(try sample(0.1))
    try await readings.waitForCount(2)
    meter.cancel()
    meter.submit(try sample(1))
    try await Task.sleep(for: .milliseconds(150))
    let values = readings.values.withLock { $0 }
    #expect(values.map(\.source) == ["system", "system"])
    #expect(values.map(\.level) == [0, 67])
}

@Test func meterKeepsChannelsSeparateAcrossPCMLayouts() throws {
    for kind in [AVAudioCommonFormat.pcmFormatFloat32, .pcmFormatInt16] {
        for interleaved in [false, true] {
            let format = try #require(AVAudioFormat(commonFormat: kind, sampleRate: 48000, channels: 2, interleaved: interleaved))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
            buffer.frameLength = 4
            if let channels = buffer.floatChannelData {
                channels[0].update(repeating: 0, count: interleaved ? 8 : 4)
                for i in 0..<4 { channels[interleaved ? 0 : 1][interleaved ? 2 * i + 1 : i] = 0.1 }
            } else {
                let channels = try #require(buffer.int16ChannelData)
                channels[0].update(repeating: 0, count: interleaved ? 8 : 4)
                for i in 0..<4 { channels[interleaved ? 0 : 1][interleaved ? 2 * i + 1 : i] = 3277 }
            }
            let levels = AudioLevelCalculator.normalizedLevels(in: buffer)
            #expect(levels.map { Int(($0 * 100).rounded()) } == [0, 67])
        }
    }
}
