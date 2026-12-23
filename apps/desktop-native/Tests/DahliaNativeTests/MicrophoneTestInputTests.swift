@preconcurrency import AVFoundation
import Synchronization
import Testing
@testable import DahliaNative

@Test func microphoneTestMeasuresTheLatestOwnedBufferAndIgnoresStoppedInput() async throws {
    let stop = CaptureStop()
    let input = MicrophoneTestInput(stop: stop)
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
    buffer.frameLength = 480
    let channels = try #require(buffer.floatChannelData)
    channels[0].update(repeating: 0, count: 480)
    for amplitude: Float in [0, 0.1] {
        channels[1].update(repeating: amplitude, count: 480)
        input.receive(buffer.audioBufferList, format: format, time: ProcessInfo.processInfo.systemUptime)
    }
    channels[1].update(repeating: 0, count: 480)
    input.finish()
    let readings = Mutex<[MicrophoneTestInput.Measurement]>([])
    await input.measure { reading in readings.withLock { $0.append(reading) } }
    let observed = readings.withLock { $0 }
    #expect(observed.count == 1)
    #expect(observed.first?.levels == [0, 67])
    #expect(observed.first?.sampleRate == 48000)
    #expect(observed.first?.buffers == 2)
    stop.request()
    let cancelled = MicrophoneTestInput(stop: stop)
    cancelled.receive(buffer.audioBufferList, format: format, time: 0)
    cancelled.finish()
    await cancelled.measure { _ in Issue.record("Received input after cancellation") }
    try stop.check()
}
