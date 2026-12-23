import AVFoundation
import Testing
@testable import DahliaNative

@Test(arguments: [RecordingSource.mic, .system])
func onlyInterruptedInputCanStartAnotherRange(source: RecordingSource) throws {
    var inputs = CaptureInputs(source: .both)
    let other: RecordingSource = source == .mic ? .system : .mic
    let original = try #require(inputs.active[source])
    let survivor = try #require(inputs.active[other])
    #expect(inputs.resume(source) == nil)
    original.stop.request(NativeError("interrupted"))
    inputs.finish(original, position: original.position)
    #expect(inputs.resume(other) == nil)
    let firstAttempt = inputs.resume(source)
    let retry = try #require(firstAttempt)
    #expect(retry.resumed)
    #expect(inputs.resume(source) == nil)
    inputs.finish(original, position: original.position)
    #expect(inputs.active[source]?.stop === retry.stop)
    #expect(!survivor.stop.stopped)
    retry.stop.request(NativeError("unavailable"))
    inputs.finish(retry, position: retry.position)
    let secondAttempt = inputs.resume(source)
    let last = try #require(secondAttempt)
    inputs.stop()
    #expect(last.stop.stopped)
    #expect(survivor.stop.stopped)
    inputs.finish(last, position: last.position)
    #expect(inputs.resume(source) == nil)
    inputs.finish(survivor, position: survivor.position)
    #expect(inputs.active.isEmpty)
    #expect(inputs.cutoff?.ended == max(last.stop.ended, survivor.stop.ended))
}

@Test(arguments: [RecordingSource.mic, .system, .both])
func interruptedLastInputDoesNotWaitForResume(source: RecordingSource) {
    var inputs = CaptureInputs(source: source)
    for range in inputs.active.values { range.stop.request(NativeError("interrupted")) }
    for range in inputs.active.values {
        inputs.finish(range, position: range.position)
        #expect(inputs.resume(range.source) == nil)
    }
    #expect(inputs.active.isEmpty)
}

@Test
func resumedRangePreservesRotatedFilesAndStartsANewTimeline() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let base = dir.appendingPathComponent("mic").path
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
    pcm.frameLength = 480
    let original = RecordingTrack(base, segmentSeconds: 0.01)
    for time in [10.0, 10.01] { original.receive(pcm.audioBufferList, format: format, time: time) }
    let first = original.finish()
    #expect(first.position.nextOrdinal == 2)
    let file = dir.appendingPathComponent("mic.caf")
    let preserved = try Data(contentsOf: file)
    let empty = RecordingTrack(base, position: first.position).finish()
    #expect(!empty.received)
    let resumed = RecordingTrack(base, position: empty.position)
    resumed.receive(pcm.audioBufferList, format: format, time: 18)
    let last = resumed.finish()
    #expect(last.received)
    #expect(last.position.origin == 10)
    #expect(last.position.nextOrdinal == 3)
    let collision = CaptureStop()
    let stale = RecordingTrack(base, stop: collision)
    stale.receive(pcm.audioBufferList, format: format, time: 30)
    #expect(!stale.finish().received)
    #expect(throws: NativeError.self) { try collision.check() }
    #expect(try Data(contentsOf: file) == preserved)
    let clips = try ["mic", "mic-1", "mic-2"].map { stem in
        let timestamp = try String(contentsOf: dir.appendingPathComponent(stem + ".start"), encoding: .utf8)
        return try RecordingClip(url: dir.appendingPathComponent(stem + ".caf"), source: "mic", start: #require(Double(timestamp)))
    }
    #expect(clips.map(\.start) == [10, 10.01, 18])
    #expect(try RecordingClip.continuousRuns(clips).map(\.count) == [2, 1])
}
