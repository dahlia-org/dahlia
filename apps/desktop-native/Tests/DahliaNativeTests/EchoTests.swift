import AVFoundation
import Testing
@testable import DahliaNative

@Test
func cancelsAlignedEchoWithoutChangingRecordings() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
    var seed: UInt32 = 42
    let noise = (0 ..< 480000).map { _ -> Float in
        seed = seed &* 1664525 &+ 1013904223
        return (Float(seed) / Float(UInt32.max) - 0.5) * 0.4
    }
    func write(_ name: String, _ start: Double, _ samples: [Float]) throws -> RecordingClip {
        let url = dir.appendingPathComponent("\(name).caf")
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(samples.count)))
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData?[0].update(from: samples, count: samples.count)
        try file.write(from: buffer)
        return RecordingClip(url: url, source: name == "mic" ? "mic" : "system", start: start)
    }
    let first = try write("system", 2, Array(noise.prefix(240000)))
    let next = try write("system-1", 7, Array(noise.suffix(240000)))
    let mic = try write("mic", 1, [Float](repeating: 0, count: 50400) + noise.map { $0 * 0.6 })
    let raw = try Data(contentsOf: mic.url)
    #expect(try EchoCancellation.filtered(mic, in: [mic]) == nil)
    #expect(try EchoCancellation.filtered(first, in: [first, mic]) == nil)
    let filtered = try #require(try EchoCancellation.filtered(mic, in: [first, next, mic]))
    #expect(filtered.frameLength == 176800)
    let samples = try #require(filtered.floatChannelData?[0])
    let tail = (144000 ..< 176000).reduce(Float.zero) { $0 + abs(samples[$1]) } / 32000
    #expect(tail < 0.01)
    #expect(try Data(contentsOf: mic.url) == raw)
}
