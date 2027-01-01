@preconcurrency import AVFoundation
import Speech
import Testing
@testable import DahliaNative

private func silence(seconds: Int = 1) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(48000 * seconds)))
    buffer.frameLength = buffer.frameCapacity
    buffer.floatChannelData?[0].initialize(repeating: 0, count: Int(buffer.frameLength))
    try file.write(from: buffer)
    return url
}

@Test func onlyContinuousClipsOnTheSameTrackShareAnAnalyzer() async throws {
    let url = try silence()
    defer { try? FileManager.default.removeItem(at: url) }
    let clips = [RecordingClip(url: url, source: "mic", start: 0), RecordingClip(url: url, source: "system", start: 0.5),
                 RecordingClip(url: url, source: "mic", start: 1), RecordingClip(url: url, source: "mic", start: 2.1)]
    let runs = try RecordingClip.continuousRuns(clips)
    #expect(runs.map { $0.map(\.start) } == [[0, 1], [0.5], [2.1]])
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let input = BatchAudioInput(clips: runs[0], reference: [], format: format)
    var frames = 0
    while let buffer = try await input.next() { frames += Int(buffer.buffer.frameLength) }
    #expect(await input.finished)
    #expect((31900...32000).contains(frames))
}

@Test func rejectsInvalidStallMinutes() {
    for minutes in [0, 4] {
        #expect(throws: NativeError.self) { try BatchTranscription(locale: .current, stallMinutes: minutes) }
    }
}

@Test func automaticLanguageUsesOnlyInstalledCandidatesAndKeepsRegionsAndScripts() throws {
    let supported = ["en_GB", "ja_JP", "en_US", "zh_CN", "zh_TW", "fr_FR"].map(Locale.init(identifier:))
    let catalog = SpeechLocaleCatalog(supported: supported, installed: Array(supported.dropLast()))
    #expect(catalog.locales == ["en-GB", "en-US", "fr-FR", "ja-JP", "zh-CN", "zh-TW"])
    #expect(catalog.detectable == ["en-GB", "en-US", "ja-JP", "zh-CN", "zh-TW"])
    func choices(_ preferred: String, _ candidates: [String]?) throws -> [String] {
        try catalog.recognitionLocales(preferred: Locale(identifier: preferred), candidates: candidates).map { $0.identifier(.bcp47) }
    }
    #expect(try choices("en-GB", ["ja-JP", "en-US", "zh-TW"]) == ["en-GB", "ja-JP", "zh-TW"])
    #expect(try choices("zh-CN", ["zh-HK", "ja-JP"]) == ["zh-TW", "ja-JP"])
    #expect(try choices("en-US", ["fr-FR", "zh-CN", "ja-JP"]) == ["zh-CN", "ja-JP"])
    #expect(try choices("ja-JP", nil) == ["ja-JP", "en-US", "zh-CN", "zh-TW"])
    #expect(throws: NativeError.self) { try choices("en-US", ["fr-FR"]) }
    #expect(throws: NativeError.self) { try choices("en-US", []) }
}

private struct ExpiredClock: BatchSpeechWatchdogClock {
    func sleep(for duration: Duration) async throws {
        #expect(duration == .seconds(120))
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil))
func cancelsAnalysisWhenTheProgressDeadlineExpires() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let clip = RecordingClip(url: URL(filePath: path), source: "mic", start: 0)
    let batch = try BatchTranscription(locale: Locale(identifier: "ja-JP"), stallMinutes: 2)
    await #expect(throws: SpeechStalled.self) {
        try await batch.recognize([clip], offset: 0, reference: [],
                                  locale: batch.locale, clock: ExpiredClock())
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil), arguments: [false, true])
func recognizesJapaneseWithOffset(suppressEcho: Bool) async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let clip = RecordingClip(url: URL(filePath: path), source: "mic", start: 9)
    let url = try silence(seconds: 10)
    defer { try? FileManager.default.removeItem(at: url) }
    let reference = RecordingClip(url: url, source: "system", start: 9)
    let batch = try BatchTranscription(locale: Locale(identifier: "ja-JP"), stallMinutes: 1)
    let lines = try await batch.recognize([clip], offset: 3, reference: suppressEcho ? [reference] : [],
                                          locale: batch.locale)
    #expect(lines.map(\.text).joined().contains("こんにちは"))
    #expect(lines.allSatisfy { $0.startMs >= 3000 && $0.endMs > $0.startMs })
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_MIXED_CAF"] != nil))
func batchRetriesOnlyUncertainWindowsAndKeepsTheNewLanguage() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_MIXED_CAF"])
    let clip = RecordingClip(url: URL(filePath: path), source: "mic", start: 0)
    let locales = ["ja-JP", "en-US"].map(Locale.init(identifier:))
    let batch = try BatchTranscription(locale: locales[0], stallMinutes: 1)
    let windows = try await batch.transcribe([clip], locales: locales)
    #expect(windows.count == 10)
    #expect(windows.first?.attempts == 1)
    #expect(windows.contains { $0.attempts == 2 && $0.lines.map(\.text).joined().lowercased().contains("hello") })
    #expect(windows.contains { $0.attempts == 1 && $0.lines.map(\.text).joined().lowercased().contains("friday") })
    #expect(windows.contains { $0.attempts == 2 && $0.lines.map(\.text).joined().contains("こんにちは") })
}

@Test func replayWindowsPreserveSamplesAndOffsetsAcrossCutsAndSilence() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    do {
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000))
        pcm.frameLength = pcm.frameCapacity
        let samples = try #require(pcm.floatChannelData)[0]
        for second in 0..<43 {
            samples.update(repeating: Float(second) / 64, count: 16000)
            try file.write(from: pcm)
        }
    }
    let input = BatchAudioInput(clips: [RecordingClip(url: url, source: "mic", start: 0)], reference: [], format: format)
    var durations: [Double] = []
    var samples: [Float] = []
    while let window = try await input.nextWindow() {
        #expect(window.start == (durations.isEmpty ? 1 : Double(durations.count * 20)))
        durations.append(window.duration)
        for packet in window.audio {
            let channel = try #require(packet.buffer.floatChannelData)[0]
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(packet.buffer.frameLength)))
        }
    }
    #expect(durations == [19, 20, 3])
    #expect(samples.count == 42 * 16000)
    #expect(samples.enumerated().allSatisfy { $0.element == Float(1 + $0.offset / 16000) / 64 })
}

@Test func replayOmitsOnlyDigitalSilenceAtTheEdges() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let packet = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000))
    packet.frameLength = packet.frameCapacity
    var window = SpeechWindow(sampleRate: format.sampleRate)
    for second in 0..<20 {
        window.append(AnalyzerInput(buffer: packet), at: second * 16000, silent: second != 3 && second != 8)
    }
    #expect(window.start == 3)
    #expect(window.duration == 6)
    #expect(window.audio.count == 6)
}

@Test func silentWindowsDoNotStartRecognition() async throws {
    let url = try silence(seconds: 41)
    defer { try? FileManager.default.removeItem(at: url) }
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let input = BatchAudioInput(clips: [RecordingClip(url: url, source: "mic", start: 0)], reference: [], format: format)
    #expect(try await input.nextWindow() == nil)
    #expect(await input.finished)
}
