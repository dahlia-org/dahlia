@preconcurrency import AVFoundation
import Speech
import Synchronization
import Testing
@testable import DahliaNative

private final class Captions: Sendable { let texts = Mutex<[String]>([]) }

@Test func captionLanguageInspectionSkipsTranslationForMatchingOrDisabledTargets() async {
    let disabled = await CaptionLanguages(locale: "en-US", target: nil).status()
    let matching = await CaptionLanguages(locale: "en-US", target: "en-GB").status()
    #expect(disabled.translation == nil)
    #expect(matching.translation == nil)
    #expect(matching.speech == disabled.speech)
}

@Test func journalSerializesBothTracksAndSealsAfterDrain() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let journal = try SpeechJournal(url: url)
    #expect(throws: (any Error).self) { try SpeechJournal(url: url) }
    try await withThrowingTaskGroup(of: Void.self) { group in
        for source in ["mic", "system"] {
            group.addTask {
                for index in 0..<100 {
                    try journal.append(TranscriptLine(startMs: index, endMs: index + 1, source: source, text: "発話\n\(index)"))
                }
            }
        }
        try await group.waitForAll()
    }
    try journal.finish()
    let records = try Data(contentsOf: url).split(separator: 10).map { try JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    #expect(records.compactMap { $0?["sequence"] as? Int } == Array(1...200))
    #expect(records.last??["count"] as? Int == 200)
    #expect(throws: NativeError.self) { try journal.append(TranscriptLine(startMs: 0, endMs: 1, source: "mic", text: "late")) }
}

@Test func journalDoesNotSealAfterTransientWriteFailure() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let fail = Mutex(false)
    let journal = try SpeechJournal(url: url) { file, data in
        if fail.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) }
        try file.write(contentsOf: data)
    }
    let line = TranscriptLine(startMs: 0, endMs: 1, source: "mic", text: "speech")
    try journal.append(line)
    fail.withLock { $0 = true }
    #expect(throws: CocoaError.self) { try journal.append(line) }
    fail.withLock { $0 = false }
    try journal.append(line)
    try journal.finish()
    let entries = try Data(contentsOf: url).split(separator: 10)
    #expect(entries.count == 2)
    #expect(throws: NativeError.self) { try journal.append(line) }
}

@Test func failedDraftRecognitionLeavesConfirmedSpeechUnsealed() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let journal = try SpeechJournal(url: url)
    try journal.append(TranscriptLine(startMs: 0, endMs: 1, source: "mic", text: "prefix"))
    let draft = LiveCaptions(source: "system", locale: Locale(identifier: "zxx"), journal: journal,
                             segments: 1, target: "", stop: CaptureStop())
    await draft.finish()
    try journal.finish()
    let entries = try Data(contentsOf: url).split(separator: 10)
    #expect(entries.count == 1)
}

@Test func boundedCaptionHistoryReplacesPartialLines() {
    var history = CaptionHistory(limit: 2)
    #expect(history.display("朝", final: false) == "朝")
    #expect(history.display("朝会", final: true) == "朝会")
    #expect(history.display(" 進捗 ", final: false) == "朝会\n進捗")
    #expect(history.display("進捗報告", final: true) == "朝会\n進捗報告")
    #expect(history.display("質問", final: false) == "進捗報告\n質問")
}

@Test func captionSelectionDiscardsOldHistoryAndKeepsThePreviewGeneration() {
    let projection = CaptionProjection(segments: 3)
    #expect(projection.receive("before", final: true) == nil)
    projection.select("first")
    let delayed = projection.receive("one", final: true)
    #expect(projection.receive("two", final: false)?.text == "one\ntwo")
    projection.select(nil)
    #expect(projection.receive("private", final: true) == nil)
    projection.select("second")
    let current = projection.receive("one", final: false)
    #expect(current?.text == "one")
    #expect(current?.revision == "second")
    #expect(delayed?.revision == "first")
}

@Test func disabledCaptionsDoNotRequireAModel() async {
    let revision = UUID().uuidString
    #expect(await CaptionChange(revision: revision, subtitleLocale: "", subtitleSource: nil).available())
    #expect(await !CaptionChange(revision: "old", subtitleLocale: "", subtitleSource: nil).available())
    #expect(await !CaptionChange(revision: revision, subtitleLocale: "", subtitleSource: .mic).available())
    #expect(await !CaptionChange(revision: revision, subtitleLocale: "ja-JP", subtitleSource: nil).available())
}

@Test func captionSelectionMatchesInstalledSpeechLanguages() async {
    let installed = await SpeechTranscriber.installedLocales
    for identifier in ["ja-JP", "en-US", "fr-FR"] {
        let supported = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier))
        let change = CaptionChange(revision: UUID().uuidString, subtitleLocale: identifier, subtitleSource: .both)
        #expect(await change.available() == (supported.map { installed.contains($0) } ?? false))
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil))
func captionChangesKeepOneContinuousJournal() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let audio = try AVAudioFile(forReading: URL(filePath: path))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let journal = try SpeechJournal(url: url)
    let settings = RecordingOptions(source: .mic, microphone: "", externalEcho: false, subtitleLocale: "ja-JP",
                                    subtitleSource: .mic, subtitleSegments: 2, translateTo: "", draftLocale: "ja-JP")
    let range = try #require(CaptureInputs(source: .mic).active[.mic])
    let track = TrackCaptions(range: range, settings: settings, journal: journal)
    let draft = try #require(track.draft)
    draft.align(start: 12, origin: 10)
    let enabled = CaptionChange(revision: UUID().uuidString, subtitleLocale: "ja-JP", subtitleSource: .mic)
    #expect(await enabled.available())
    track.select(enabled)
    let off = CaptionChange(revision: UUID().uuidString, subtitleLocale: "", subtitleSource: nil)
    var hidden = false
    while audio.framePosition < audio.length {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 4096))
        try audio.read(into: buffer)
        if !hidden, audio.framePosition >= audio.length / 3 {
            hidden = true
            track.select(off)
        }
        track.submit(buffer)
    }
    range.stop.request()
    await draft.finish()
    try journal.finish()
    let entries = try Data(contentsOf: url).split(separator: 10).map { try JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let lines = entries.compactMap { $0?["line"] as? [String: Any] }
    #expect(lines.compactMap { $0["text"] as? String }.joined().contains("こんにちは"))
    #expect(lines.allSatisfy { ($0["startMs"] as? Int ?? -1) >= 2000 })
    #expect(entries.last??["count"] as? Int == lines.count)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil))
func recognizesStreamingJapanese() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    try await checkStreaming(path: path, locale: "ja-JP", phrase: "こんにちは")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil))
func recognizesStreamingEnglish() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"])
    try await checkStreaming(path: path, locale: "en-US", phrase: "hello")
}

private func checkStreaming(path: String, locale: String, phrase: String) async throws {
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let stream = AsyncStream<AVAudioPCMBuffer>.makeStream()
    let captions = Captions()
    let confirmed = Mutex<[TranscriptLine]>([])
    while file.framePosition < file.length {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096))
        try file.read(into: buffer)
        stream.continuation.yield(buffer)
    }
    stream.continuation.finish()
    try await LiveCaptions.recognize(stream.stream, locale: Locale(identifier: locale), confirmed: { text, start, end in
        confirmed.withLock { $0.append(TranscriptLine(startMs: start, endMs: end, source: "mic", text: text)) }
    }) { text, _ in
        captions.texts.withLock { $0.append(text) }
    }
    #expect(captions.texts.withLock { $0.joined().lowercased().contains(phrase) })
    #expect(confirmed.withLock { $0.map(\.text).joined().lowercased().contains(phrase) })
    #expect(confirmed.withLock { $0.allSatisfy { $0.startMs >= 0 && $0.endMs > $0.startMs } })
}
