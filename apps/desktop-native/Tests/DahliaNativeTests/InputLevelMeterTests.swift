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
