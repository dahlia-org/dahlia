#if DAHLIA_AUDIO_FIXTURE
@preconcurrency import AVFoundation

func feedFixture(_ track: any AudioInputSink, stop: CaptureStop, firstSystemInput: Bool = false, ready: () throws -> Void) async throws {
    let environment = ProcessInfo.processInfo.environment
    guard let path = environment["DAHLIA_TEST_JA_CAF"] else {
        throw NativeError("Missing synthetic input")
    }
    let interrupt = environment["DAHLIA_TEST_INTERRUPT_SYSTEM"] == "1" && firstSystemInput
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let format = file.processingFormat
    let start = ProcessInfo.processInfo.systemUptime
    try ready()
    while !stop.stopped, file.framePosition < file.length {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
            throw NativeError("Failed to allocate audio buffer")
        }
        let time = start + Double(file.framePosition) / format.sampleRate
        if interrupt, time - start >= 2 { throw NativeError("Mac の出力先または音声形式が変わりました。") }
        try file.read(into: buffer)
        if buffer.frameLength == 0 { break }
        track.receive(buffer.audioBufferList, format: format, time: time)
        try await Task.sleep(for: .seconds(Double(buffer.frameLength) / format.sampleRate))
    }
    await stop.wait()
}
#endif
