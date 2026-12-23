import AVFoundation
import Testing
@testable import DahliaNative

private func change(_ source: RecordingSource, enabled: Bool, microphone: String? = nil) -> InputChange {
    InputChange(revision: UUID().uuidString, source: source, enabled: enabled, microphone: microphone)
}

@Test(arguments: [RecordingSource.mic, .system])
func inputChangeKeepsAtLeastOneRunningSource(source: RecordingSource) throws {
    var inputs = CaptureInputs(source: source)
    let original = try #require(inputs.active[source])
    inputs.began(original)
    let other: RecordingSource = source == .mic ? .system : .mic
    let disable = change(source, enabled: false)
    let enable = change(other, enabled: true, microphone: other == .mic ? "USB" : nil)
    #expect(throws: NativeError.self) { try inputs.change(disable) }
    let added = try #require(try inputs.change(enable))
    #expect(throws: NativeError.self) { try inputs.change(disable) }
    #expect(!original.stop.stopped)
    inputs.began(added)
    #expect(throws: NativeError.self) { try inputs.change(enable) }
    #expect(try inputs.change(disable) == nil)
    #expect(original.stop.stopped)
    #expect(!added.stop.stopped)
    #expect(throws: NativeError.self) { try inputs.change(change(other, enabled: false)) }
    #expect(inputs.finish(original, position: original.position) == nil)
    #expect(inputs.resume(source) == nil)
    let newRange = try #require(try inputs.change(change(source, enabled: true, microphone: source == .mic ? "" : nil)))
    #expect(newRange.stop !== original.stop)
    #expect(!added.stop.stopped)
    inputs.stop()
    #expect(newRange.stop.stopped && added.stop.stopped)
    #expect(throws: NativeError.self) { try inputs.change(enable) }
}

@Test
func inputChangeValidatesDeviceBeforeStoppingAndKeepsNewChoiceOnRecovery() throws {
    var inputs = CaptureInputs(source: .mic, microphone: "first")
    let original = try #require(inputs.active[.mic])
    inputs.began(original)
    for invalid in [change(.both, enabled: false), change(.mic, enabled: true), change(.mic, enabled: true, microphone: "first"),
                    change(.mic, enabled: true, microphone: "a\0b"), change(.system, enabled: true, microphone: "USB")] {
        #expect(throws: NativeError.self) { try inputs.change(invalid) }
    }
    #expect(!original.stop.stopped)
    let request = change(.mic, enabled: true, microphone: "new")
    #expect(try inputs.change(request) == nil)
    #expect(original.stop.stopped)
    let replacement = inputs.finish(original, position: original.position)
    let next = try #require(replacement)
    #expect(next.microphone == "new" && next.change == request)
    inputs.began(next)
    let system = try #require(try inputs.change(change(.system, enabled: true)))
    inputs.began(system)
    next.stop.request(NativeError("unavailable"))
    inputs.finish(next, position: next.position, failed: true)
    let recovery = inputs.resume(.mic)
    let resumed = try #require(recovery)
    #expect(resumed.microphone == "new")
    #expect(!system.stop.stopped)
}

@Test(arguments: [true, false])
func inputChangeCannotRestartAfterStopOrDrainFailure(stop: Bool) throws {
    var inputs = CaptureInputs(source: .mic)
    let original = try #require(inputs.active[.mic])
    inputs.began(original)
    _ = try inputs.change(change(.mic, enabled: true, microphone: "new"))
    if stop { inputs.stop() }
    #expect(inputs.finish(original, position: original.position, failed: !stop) == nil)
    #expect(inputs.active.isEmpty)
    #expect(inputs.cutoff?.ended == original.stop.ended)
}

@Test
func inputChangeKeepsTimestampsAndEchoPolicyForEachMicrophone() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let base = dir.appendingPathComponent("mic").path
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
    pcm.frameLength = 480
    var inputs = CaptureInputs(source: .mic)
    let first = try #require(inputs.active[.mic])
    let builtIn = RecordingTrack(base, segmentSeconds: 0.01, stop: first.stop)
    builtIn.enableEchoCancellation()
    inputs.began(first)
    for time in [10.0, 10.01] { builtIn.receive(pcm.audioBufferList, format: format, time: time) }
    _ = try inputs.change(change(.mic, enabled: true, microphone: "USB"))
    let replacement = inputs.finish(first, position: builtIn.finish().position)
    let next = try #require(replacement)
    let external = RecordingTrack(base, position: next.position)
    external.receive(pcm.audioBufferList, format: format, time: 10.02)
    let result = external.finish()
    #expect(result.position.nextOrdinal == 3)
    #expect(result.position.origin == 10)
    let clips = ["mic", "mic-1", "mic-2"].enumerated().map { ordinal, stem in
        RecordingClip(url: dir.appendingPathComponent(stem + ".caf"), source: "mic", start: 10 + Double(ordinal) / 100)
    }
    #expect(clips.map(\.usesEchoCancellation) == [true, true, false])
    #expect(try RecordingClip.continuousRuns(clips).map(\.count) == [2, 1])
    try Data().write(to: dir.appendingPathComponent("echo.enabled"))
    #expect(try RecordingClip.continuousRuns(clips).map(\.count) == [3])
}
