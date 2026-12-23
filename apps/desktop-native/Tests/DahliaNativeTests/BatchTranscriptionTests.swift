@preconcurrency import AVFoundation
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

private struct LanguageStub: BatchLanguageDetecting {
    let answers: [URL: Result<String, BatchLanguageDetectorError>]
    var expected: Set<String> = ["ja", "en"]

    func detectLanguage(audioURL: URL, allowedLanguageIdentifiers: Set<String>?) async throws -> BatchLanguageDetectionOutcome {
        #expect(allowedLanguageIdentifiers == expected)
        return .detected(languageIdentifier: try #require(answers[audioURL]).get(), logProbability: nil)
    }

    func unload() async {}
}

@Test func speechCatalogKeepsRegionsAndSeparatesDetectionSupport() {
    let locales = ["en_GB", "ja_JP", "en_US", "en-GB", "eo_001", "zh_TW"].map(Locale.init(identifier:))
    let catalog = SpeechLocaleCatalog(supported: locales)
    #expect(catalog.locales == ["en-GB", "en-US", "eo-001", "ja-JP", "zh-TW"])
    #expect(catalog.detectable == ["en-GB", "en-US", "ja-JP", "zh-TW"])
}

@Test func automaticLanguageKeepsSelectedChineseScriptAndPreferredEnglishRegion() async throws {
    let clip = RecordingClip(url: URL(filePath: "fixture.caf"), source: "mic", start: 0)
    let supported = ["zh_CN", "zh_TW", "en_US", "en_GB"].map(Locale.init(identifier:))
    for (preferred, answer, expected) in [("zh-CN", "zh", "zh_TW"), ("en-GB", "en", "en_GB")] {
        let detector = LanguageStub(answers: [clip.url: .success(answer)], expected: ["zh", "en"])
        let plan = try await BatchLanguagePlan.resolve([clip], preferred: Locale(identifier: preferred),
            candidates: ["zh-TW", "en-US"], supported: supported, detector: detector)
        #expect(plan.locales[clip.url]?.identifier == expected)
    }
    #expect(SpeechLocaleCatalog.eligible(supported, candidates: nil) == supported)
}

@Test func automaticLanguageNeverFallsBackOutsideTheSelection() async throws {
    let clip = RecordingClip(url: URL(filePath: "fixture.caf"), source: "mic", start: 0)
    let detector = LanguageStub(answers: [clip.url: .failure(.inferenceFailed)], expected: ["ja", "zh"])
    let supported = ["en_US", "ja_JP", "zh_CN"].map(Locale.init(identifier:))
    for (preferred, expected) in [("ja-JP", "ja_JP"), ("en-US", "zh_CN")] {
        let plan = try await BatchLanguagePlan.resolve([clip], preferred: Locale(identifier: preferred),
            candidates: ["zh-CN", "ja-JP"], supported: supported, detector: detector)
        #expect(plan.fallbackCount == 1)
        #expect(plan.locales[clip.url]?.identifier == expected)
    }
    let invalid = LanguageStub(answers: [clip.url: .success("en")], expected: ["ja", "zh"])
    let plan = try await BatchLanguagePlan.resolve([clip], preferred: Locale(identifier: "ja-JP"),
        candidates: ["ja-JP", "zh-CN"], supported: supported, detector: invalid)
    #expect(plan.fallbackCount == 1)
    #expect(plan.locales[clip.url]?.identifier == "ja_JP")
}

@Test func automaticLanguageSplitsContinuousAudioButKeepsAdjacentSameLanguage() async throws {
    let urls = try (0..<3).map { _ in try silence() }
    defer { for url in urls { try? FileManager.default.removeItem(at: url) } }
    let clips = urls.enumerated().map { RecordingClip(url: $1, source: "mic", start: Double($0)) }
    let supported = ["ja_JP", "en_GB", "en_US", "de_DE"].map(Locale.init(identifier:))
    let plan = try await BatchLanguagePlan.resolve(clips, preferred: Locale(identifier: "en-US"), candidates: ["ja-JP", "en-US"],
        supported: supported, detector: LanguageStub(answers: [urls[0]: .success("ja"), urls[1]: .success("ja"), urls[2]: .failure(.inferenceFailed)]))
    #expect(plan.fallbackCount == 1)
    #expect(plan.locales[urls[2]]?.identifier == "en_US")
    #expect(try RecordingClip.continuousRuns(clips, locales: plan.locales).map { $0.map(\.start) } == [[0, 1], [2]])
    for failure in [BatchLanguageDetectorError.modelPreparationFailed, .audioLoadingFailed] {
        await #expect(throws: NativeError.self) {
            try await BatchLanguagePlan.resolve(clips, preferred: .current, candidates: ["ja-JP", "en-US"],
                supported: supported, detector: LanguageStub(answers: [urls[0]: .failure(failure)]))
        }
    }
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
        try await batch.recognize([clip], offset: 0, reference: [], clock: ExpiredClock())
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
    let lines = try await batch.recognize([clip], offset: 3, reference: suppressEcho ? [reference] : [])
    #expect(lines.map(\.text).joined().contains("こんにちは"))
    #expect(lines.allSatisfy { $0.source == "mic" && $0.startMs >= 3000 && $0.endMs > $0.startMs })
}
