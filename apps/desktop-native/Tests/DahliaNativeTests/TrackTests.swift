import AVFoundation
import Testing
@testable import DahliaNative

@Test(arguments: [false, true])
func savesCopiedPCMAndFirstTimestamp(interleaved: Bool) throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let caf = base.appendingPathExtension("caf")
    let start = base.appendingPathExtension("start")
    defer {
        try? FileManager.default.removeItem(at: caf)
        try? FileManager.default.removeItem(at: start)
    }
    let track = RecordingTrack(base.path)
    let format = try #require(AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: interleaved
    ))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
    buffer.frameLength = 512
    let samples = try #require(buffer.floatChannelData)
    samples[0][0] = 0.25
    track.receive(buffer.audioBufferList, format: format, time: 3)
    samples[0][0] = 0.5
    track.receive(buffer.audioBufferList, format: format, time: 4)
    #expect(track.finish().received)
    let file = try AVAudioFile(forReading: caf)
    #expect(file.length == 1024)
    let output = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024))
    try file.read(into: output)
    #expect(output.floatChannelData?[0][0] == 0.25)
    #expect(output.floatChannelData?[0][512] == 0.5)
    #expect(try String(contentsOf: start, encoding: .utf8) == "3.0")
}

@Test
func rotatesAfterTimeLimitWithoutOverwritingPreviousClip() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let track = RecordingTrack(dir.appendingPathComponent("mic").path, segmentSeconds: 0.01)
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
    pcm.frameLength = 480
    for time in [10.0, 10.01] {
        track.receive(pcm.audioBufferList, format: format, time: time)
    }
    #expect(track.finish().received)
    for name in ["mic", "mic-1"] {
        let file = try AVAudioFile(forReading: dir.appendingPathComponent(name + ".caf"))
        #expect(file.length == 480)
    }
    #expect(try String(contentsOf: dir.appendingPathComponent("mic-1.start"), encoding: .utf8) == "10.01")
}

@Test
func engineChangeSignalsInterruption() async {
    let stop = CaptureStop()
    let engine = AVAudioEngine()
    let observer = stop.observe(engine)
    defer { NotificationCenter.default.removeObserver(observer) }
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
    await stop.wait()
    #expect(throws: NativeError.self) { try stop.check() }
}

@Test
func backlogDrainsFailedTrackAndKeepsOtherInput() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let queue = DispatchQueue(label: "test.slow.writer")
    let stop = CaptureStop()
    let mic = RecordingTrack(dir.appendingPathComponent("mic").path, stop: stop, queue: queue)
    let system = RecordingTrack(dir.appendingPathComponent("system").path, queue: queue)
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48))
    pcm.frameLength = 48
    queue.suspend()
    system.receive(pcm.audioBufferList, format: format, time: 1)
    for _ in 0 ..< 257 { mic.receive(pcm.audioBufferList, format: format, time: 1) }
    system.receive(pcm.audioBufferList, format: format, time: 2)
    queue.resume()
    #expect(mic.finish().received)
    #expect(system.finish().received)
    #expect(throws: NativeError.self) { try stop.check() }
    #expect(try AVAudioFile(forReading: dir.appendingPathComponent("mic.caf")).length == 256 * 48)
    #expect(try AVAudioFile(forReading: dir.appendingPathComponent("system.caf")).length == 96)
}

@Test
func writeFailureDuringDrainIsReported() throws {
    let queue = DispatchQueue(label: "test.failed.writer")
    let stop = CaptureStop()
    let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let track = RecordingTrack(missing.appendingPathComponent("mic").path, stop: stop, queue: queue)
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48))
    pcm.frameLength = 48
    queue.suspend()
    track.receive(pcm.audioBufferList, format: format, time: 1)
    stop.request()
    queue.resume()
    #expect(!track.finish().received)
    #expect(throws: (any Error).self) { try stop.check() }
}

@Test
func interruptKeepsFirstCutoff() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let stop = CaptureStop()
    stop.request(NativeError("interrupted"))
    try stop.persistCutoff(to: file)
    let first = try String(contentsOf: file, encoding: .utf8)
    #expect((Int64(first) ?? 0) > 0)
    try await Task.sleep(for: .milliseconds(5))
    stop.request()
    try stop.persistCutoff(to: file)
    #expect(try String(contentsOf: file, encoding: .utf8) == first)
}
