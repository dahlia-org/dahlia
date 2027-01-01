@preconcurrency import AVFoundation
import Speech
import CoreMedia
import Synchronization
import Testing
@testable import DahliaNative

private extension CaptionChange {
    func available(detection: CaptionDetection? = nil) async -> Bool {
        await resolved(detection: detection) != nil
    }
}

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

@Test func unavailableLanguageSealsAnEmptyJournalForNormalAudioCompletion() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let journal = try SpeechJournal(url: url)
    let draft = LiveCaptions(source: "mic", locale: Locale(identifier: "zxx"), journal: journal,
                             segments: 1, target: "", stop: CaptureStop())
    await draft.finish()
    try journal.finish()
    let seal = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: url))
    #expect(seal == ["count": 0])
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
    let projection = CaptionProjection(segments: 2)
    projection.select("live")
    #expect(projection.receive("朝", final: false)?.text == "朝")
    #expect(projection.receive("朝会", final: true)?.text == "朝会")
    #expect(projection.receive(" 進捗 ", final: false)?.text == "朝会\n進捗")
    #expect(projection.receive("進捗報告", final: true)?.text == "朝会\n進捗報告")
    #expect(projection.receive("質問", final: false)?.text == "進捗報告\n質問")
    #expect(projection.receive("", final: true)?.text == "朝会\n進捗報告")
}

@Test func correctionsInvalidateCachedAndPendingTranslations() throws {
    let projection = CaptionProjection(segments: 2)
    projection.select("live")
    let original = try #require(projection.receive("We can", final: false)?.nextTranslation)
    _ = projection.translated(original, to: "Nous pouvons")
    let corrected = try #require(projection.receive("We can't", final: true))
    #expect(corrected.entries.first?.line.translation == nil)
    #expect(projection.translated(original, to: "Nous pouvons") == nil)
    #expect(corrected.nextTranslation?.line.text == "We can't")
}

@Test func translationFailuresLeaveTheOriginalAndAdvanceToTheNextUtterance() throws {
    let projection = CaptionProjection(segments: 2)
    projection.select("live")
    let first = try #require(projection.receive("one", final: false)?.nextTranslation)
    _ = projection.translated(first, to: nil)
    let confirmed = try #require(projection.receive("one", final: true))
    #expect(confirmed.nextTranslation == nil)
    #expect(confirmed.entries.first?.line == CaptionLine(text: "one", partial: false, translationFailed: true))
    let second = try #require(projection.receive("two", final: false)?.nextTranslation)
    #expect(second.line.text == "two")
    let failed = try #require(projection.translated(second, to: " "))
    #expect(failed.entries.allSatisfy { $0.line.translationFailed == true && $0.line.translation == nil })
    #expect(failed.nextTranslation == nil)
    let revised = try #require(projection.receive("three", final: true)?.nextTranslation)
    #expect(revised.line.translationFailed == nil)
}

@Test func retiredCaptionIsRejectedEvenIfTheSelectionChangesWhileEncoding() throws {
    struct DelayedEvent: Encodable {
        let projection: CaptionProjection
        func encode(to encoder: Encoder) throws {
            projection.select(nil)
            projection.select("same")
            var value = encoder.singleValueContainer()
            try value.encode("retired")
        }
    }
    let projection = CaptionProjection(segments: 1)
    projection.select("same")
    let entry = try #require(projection.receive("old", final: true)?.nextTranslation)
    let preview = try #require(projection.translated(entry, to: "以前"))
    #expect(projection.matches(preview))
    let sent = RecordingOutput.send(DelayedEvent(projection: projection)) { projection.matches(preview) }
    #expect(!sent)
    #expect(!projection.matches(preview))
}

@Test func translationsStayWithTheirOriginal() throws {
    let projection = CaptionProjection(segments: 2)
    projection.select("live")
    let first = try #require(projection.receive("朝", final: false)?.entries.first)
    _ = projection.receive("朝会", final: false)
    #expect(projection.translated(first, to: "Morning") == nil)
    let meeting = try #require(projection.receive("朝会です", final: true)?.entries.first)
    #expect(meeting.line.translation == nil)
    let next = try #require(projection.receive("予定", final: false)?.entries.last)
    let updated = try #require(projection.translated(meeting, to: "Morning meeting"))
    #expect(updated.entries.map(\.line) == [CaptionLine(text: "朝会です", partial: false, translation: "Morning meeting"),
                                           CaptionLine(text: "予定", partial: true)])
    _ = projection.receive("予算", final: false)
    #expect(projection.translated(next, to: "Plans") == nil)
    _ = projection.receive("予算", final: true)
    _ = projection.receive("朝会です", final: false)
    #expect(projection.translated(meeting, to: "Old meeting") == nil)
    let pending = try #require(projection.latest?.entries.last)
    projection.select("changed")
    _ = projection.receive("朝会です", final: false)
    #expect(projection.translated(pending, to: "Old meeting") == nil)
}

@Test func emptyInterimSpeechPreservesTheVisibleWords() throws {
    let projection = CaptionProjection(segments: 4)
    projection.select("live")
    let words = try #require(projection.receive("会議の", final: false))
    #expect(projection.receive("  ", final: false) == nil)
    #expect(projection.receive("", final: false, locale: Locale(identifier: "en-US")) == nil)
    #expect(projection.matches(words))
    #expect(projection.receive("会議の予定", final: false)?.text == "会議の予定")
}

@Test func aLatePrefixTranslationIsCompletedBeforeNewInterimSpeech() throws {
    let projection = CaptionProjection(segments: 2)
    projection.select("live")
    let prefix = try #require(projection.receive("朝", final: false)?.nextTranslation)
    _ = projection.receive("朝会", final: true)
    _ = projection.receive("次", final: false)
    #expect(projection.translated(prefix, to: "Morning") == nil)
    let updated = try #require(projection.receive("次の", final: false))
    let pending = try #require(updated.nextTranslation)
    #expect(pending.line.text == "朝会")
    let translated = try #require(projection.translated(pending, to: "Morning meeting"))
    #expect(translated.nextTranslation?.line.text == "次の")
}

@Test(arguments: [RecordingSource.mic, .system])
func captionPreferenceFollowsConfirmedInputChanges(preferred: RecordingSource) async throws {
    let other: RecordingSource = preferred == .mic ? .system : .mic
    let settings = RecordingOptions(source: other, microphone: "", externalEcho: false, subtitleLocale: "ja-JP",
                                    subtitleSource: preferred, subtitleSegments: 2, translateTo: "")
    let session = CaptionSession(settings: settings, journal: nil)
    let inputs = CaptureInputs(source: .both)
    let solo = await session.attach(try #require(inputs.active[other]))
    #expect(solo.separateDisplay != nil)
    let added = await session.attach(try #require(inputs.active[preferred]))
    await session.inputChanged(preferred, enabled: true) {}
    #expect(added.separateDisplay != nil)
    #expect(solo.separateDisplay == nil)
    await session.detach(preferred)
    #expect(solo.separateDisplay == nil)
    await session.inputChanged(preferred, enabled: false) {}
    #expect(solo.separateDisplay != nil)
    await session.detach(other)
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

@Test func unchangedCaptionKeepsItsTranslationAndCommitsTheFinal() throws {
    let projection = CaptionProjection(segments: 2)
    let english = Locale(identifier: "en-US"), japanese = Locale(identifier: "ja-JP")
    projection.select("current")
    let partial = try #require(projection.receive("Hello", final: false, locale: english))
    #expect(projection.receive("Hello", final: false, locale: english) == nil)
    let entry = try #require(partial.entries.first)
    _ = projection.translated(entry, to: "こんにちは")
    let final = try #require(projection.receive(" Hello ", final: true, locale: english))
    #expect(final.entries.first?.line == CaptionLine(text: "Hello", partial: false, translation: "こんにちは"))
    #expect(projection.receive("next", final: false, locale: english)?.text == "Hello\nnext")
    #expect(!projection.matches(partial))
    #expect(projection.receive("Hello\nnext", final: false, locale: japanese)?.locale == japanese)
}

@Test func delayedFinalPrecedesTheNextPreviewWithoutRevivingStaleOutput() throws {
    let projection = CaptionProjection(segments: 3)
    let english = Locale(identifier: "en-US"), japanese = Locale(identifier: "ja-JP")
    projection.select("visible")
    let first = projection.selection.at(0), second = projection.selection.at(320_000)
    let partial = try #require(projection.receive("next", final: false, locale: english, window: second))
    let merged = try #require(projection.receive("earlier", final: true, locale: english, window: first))
    #expect(merged.text == "earlier\nnext")
    #expect(!projection.matches(partial))
    #expect(projection.receive("stale", final: false, locale: english, window: first) == nil)
    #expect(projection.failure(for: first, stop: CaptureStop()) == nil)
    #expect(projection.matches(merged))
    #expect(projection.receive("next final", final: true, locale: english, window: second)?.text == "earlier\nnext final")
    #expect(projection.receive("tail", final: true, locale: english, window: first)?.text == "earlier\ntail\nnext final")
    let newest = try #require(projection.receive("now", final: false, locale: english, window: second))
    #expect(projection.receive("older words", final: true, locale: english, window: first)?.text == "older words\nnext final\nnow")
    #expect(!projection.matches(newest))
    #expect(projection.receive("次", final: false, locale: japanese, window: second)?.text == "次")
    #expect(projection.receive("old language", final: true, locale: english, window: first) == nil)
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
                                    subtitleSource: .mic, subtitleSegments: 2, translateTo: "")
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
        track.submit(buffer, captured: track.captureGeneration)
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
    let stream = AsyncStream<LiveCaptions.Packet>.makeStream()
    let captions = Captions()
    let confirmed = Mutex<[TranscriptLine]>([])
    while file.framePosition < file.length {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096))
        try file.read(into: buffer)
        stream.continuation.yield(.init(buffer))
    }
    stream.continuation.finish()
    try await LiveCaptions.recognize(stream.stream, locale: Locale(identifier: locale), confirmed: { text, start, end in
        confirmed.withLock { $0.append(TranscriptLine(startMs: start, endMs: end, source: "mic", text: text)) }
    }) { text, _, _, _ in
        captions.texts.withLock { $0.append(text) }
    }
    #expect(captions.texts.withLock { $0.joined().lowercased().contains(phrase) })
    #expect(confirmed.withLock { $0.map(\.text).joined().lowercased().contains(phrase) })
    #expect(confirmed.withLock { $0.allSatisfy { $0.startMs >= 0 && $0.endMs > $0.startMs } })
}

@Test func confidentSpeechSkipsReplayButMissingOrWeakSpeechRetries() {
    func candidate(_ duration: Double, _ confidence: Double) -> SpeechEvidence {
        var result = SpeechEvidence()
        for _ in 0..<2 { result.add(duration: duration / 2, confidence: confidence) }
        return result
    }
    func prefers(_ alternative: SpeechEvidence, over current: SpeechEvidence) -> Bool {
        SpeechEvidence.winner([current, alternative]) == 1
    }
    let current = candidate(2, 0.8)
    let short = candidate(1.4, 0.95)
    #expect(!short.needsRetry(duration: 2))
    #expect(!short.hasLanguageEvidence)
    #expect(prefers(current, over: short))
    #expect(candidate(1.5, 0.95).hasLanguageEvidence)
    #expect(!candidate(2, 0.95).needsRetry(duration: 3))
    #expect(candidate(2, 0.95).needsRetry(duration: 7))
    #expect(candidate(2, 0.5).needsRetry(duration: 2))
    #expect(SpeechEvidence().needsRetry(duration: 3))
    #expect(!candidate(0.4, 1).needsRetry(duration: 0.4))
    #expect(!prefers(candidate(0.4, 1), over: SpeechEvidence()))
    #expect(!prefers(candidate(2, 0.85), over: current))
    #expect(prefers(candidate(2, 0.95), over: current))
    var full = SpeechEvidence()
    for _ in 0..<7 { full.add(duration: 1, confidence: 0.9) }
    #expect(prefers(full, over: candidate(2, 0.99)))
    var sustained = SpeechEvidence()
    for _ in 0..<7 { sustained.add(duration: 1, confidence: 0.80) }
    let brief = candidate(1.5, 0.95)
    #expect(prefers(sustained, over: brief))
    #expect(!prefers(brief, over: sustained))
}

@Test func fixedCaptionOverrideOnlyProjectsTheRequestedCandidate() {
    let projection = CaptionProjection(segments: 2)
    let en = Locale(identifier: "en-US")
    projection.select("fixed", fixedCandidate: en)
    #expect(projection.receive("other", final: true, locale: Locale(identifier: "ja-JP")) == nil)
    #expect(projection.receive("selected", final: true, locale: en)?.text == "selected")
}

@Test func automaticCaptionsResetTranslatedHistoryWhenTheLanguageChanges() {
    let projection = CaptionProjection(segments: 4)
    projection.select("auto")
    let japanese = Locale(identifier: "ja-JP")
    let english = Locale(identifier: "en-US")
    let delayed = projection.receive("前の発話", final: true, locale: japanese)!
    #expect(projection.matches(delayed))
    let preview = projection.receive("Good morning.", final: true, locale: english)
    #expect(!projection.matches(delayed))
    #expect(preview?.locale == english)
    #expect(preview?.text == "Good morning.")
    #expect(projection.receive("次の発話", final: false, locale: japanese)?.text == "次の発話")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_MIXED_CAF"] != nil))
func liveDraftSavesOnlySelectedFinalCaptions() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_MIXED_CAF"])
    let stream = AsyncStream<LiveCaptions.Packet>.makeStream()
    let captions = Mutex<[(String, Bool, String)]>([])
    let saved = Mutex<[TranscriptLine]>([])
    let detection = CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP", "en-US"])
    let change = CaptionChange(revision: UUID().uuidString, subtitleLocale: "auto", subtitleSource: .both)
    #expect(await change.resolved(detection: detection)?.map { $0.identifier(.bcp47) } == ["ja-JP", "en-US"])
    #expect(await !change.available(detection: CaptionDetection(preferred: "ja-JP", candidates: ["zxx"])))
    let producer = Task { [continuation = stream.continuation] in
        defer { continuation.finish() }
        let audio = try AVAudioFile(forReading: URL(filePath: path))
        while audio.framePosition < audio.length {
            let frames = AVAudioFrameCount(audio.processingFormat.sampleRate / 10)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: frames))
            try audio.read(into: buffer)
            continuation.yield(.init(buffer))
            if audio.framePosition <= Int64(audio.processingFormat.sampleRate * 10) {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    defer { producer.cancel() }
    try await LiveCaptions.recognize(stream.stream, locale: Locale(identifier: "ja-JP"), detection: detection,
                                     confirmed: { text, start, end in
        saved.withLock { $0.append(TranscriptLine(startMs: start, endMs: end, source: "mic", text: text)) }
    }) { text, final, locale, _ in
        captions.withLock { $0.append((text, final, locale.identifier(.bcp47))) }
    }
    try await producer.value
    let events = captions.withLock { $0 }
    #expect(events.first?.1 == false)
    let lines = events.filter { $0.1 && !$0.0.isEmpty }
    #expect(lines.first?.2 == "ja-JP")
    #expect(lines.contains { $0.2 == "en-US" && $0.0.lowercased().contains("friday") })
    #expect(lines.last?.2 == "ja-JP")
    let draft = saved.withLock { $0 }
    #expect(draft.map(\.text) == lines.map { $0.0 })
    #expect(zip(draft, draft.dropFirst()).allSatisfy { $0.endMs <= $1.startMs })
    #expect((draft.last?.endMs ?? 0) > 160_000)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil && ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil))
func automaticDraftSealsShortTailWithCaptionsHidden() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let languages = url.deletingPathExtension().appendingPathExtension("languages")
    defer { try? FileManager.default.removeItem(at: languages) }
    let journal = try SpeechJournal(url: url)
    let options = RecordingOptions(source: .mic, microphone: "", externalEcho: false, subtitleLocale: "auto",
                                   subtitleSource: nil, subtitleSegments: 1, translateTo: "",
                                   captionDetection: CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP", "en-US"]))
    let range = try #require(CaptureInputs(source: .mic).active[.mic])
    let track = TrackCaptions(range: range, settings: options, journal: journal)
    let draft = try #require(track.draft)
    draft.align(start: 12, origin: 10)
    let frames = AVAudioFrameCount(file.processingFormat.sampleRate * 4.1)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
    try file.read(into: buffer)
    let silenceFrames = AVAudioFrameCount(file.processingFormat.sampleRate / 2)
    let silence = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: silenceFrames))
    silence.frameLength = silenceFrames
    let channels = try #require(silence.floatChannelData)
    for channel in 0..<Int(file.processingFormat.channelCount) {
        channels[channel].update(repeating: 0, count: Int(silenceFrames))
    }
    for _ in 0..<10 { track.submit(silence, captured: track.captureGeneration) }
    track.submit(buffer, captured: track.captureGeneration)
    track.submit(silence, captured: track.captureGeneration)
    range.stop.request()
    await draft.finish()
    try journal.finish()
    #expect(!FileManager.default.fileExists(atPath: languages.path))
    let entries = try Data(contentsOf: url).split(separator: 10).map { try JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let lines = entries.compactMap { $0?["line"] as? [String: Any] }
    #expect(lines.first?["startMs"] as? Int == 7000)
    #expect(lines.compactMap { $0["text"] as? String }.joined().contains("こんにちは"))
    #expect(entries.last??["count"] as? Int == lines.count)
}

@Test func provisionalWindowRespectsHistoryAndFixedDraftCanShareAnAutomaticOverride() {
    let projection = CaptionProjection(segments: 1)
    let en = Locale(identifier: "en-US")
    let automatic = CaptionDetection.sharesFixedDraft("en-US", candidates: [en])
    projection.select("auto", automatic: automatic)
    let original = projection.selection
    #expect(projection.selection.automatic)
    #expect(!CaptionDetection.sharesFixedDraft("en-US", candidates: [Locale(identifier: "ja-JP"), en]))
    #expect(projection.receive("first\nsecond\npartial", final: false)?.text == "partial")
    projection.select(nil)
    #expect(!projection.selection.automatic)
    projection.select("fixed")
    #expect(projection.receive("stale", final: false, locale: en, window: original) == nil)
    #expect(projection.receive("fixed", final: true, locale: en)?.text == "fixed")
    projection.select(nil)
    #expect(projection.receive("late", final: true) == nil)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil && ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil))
func automaticDisplayRunsIndependentlyOfFixedJapanese() async throws {
    let mixed = ProcessInfo.processInfo.environment["DAHLIA_TEST_MIXED_CAF"]
    let file = try AVAudioFile(forReading: URL(filePath: #require(mixed ?? ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])))
    let ja = Locale(identifier: "ja-JP")
    let detection = CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP", "en-US"])
    let projection = CaptionProjection(segments: 1)
    projection.select("auto")
    let stream = AsyncStream<LiveCaptions.Packet>.makeStream()
    while file.framePosition < file.length {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096))
        try file.read(into: buffer)
        stream.continuation.yield(.init(buffer, display: projection.selection))
    }
    stream.continuation.finish()
    let events = Captions()
    try await LiveCaptions.recognize(stream.stream, locale: ja, detection: detection, projection: projection,
                                     displayOnly: true, confirmed: { _, _, _ in
        Issue.record("A display-only final reached the draft")
    }) { _, final, locale, _ in
        events.texts.withLock { $0.append((final ? "final-" : "partial-") + locale.identifier(.bcp47)) }
    }
    if mixed != nil {
        let display = events.texts.withLock { $0 }
        let english = try #require(display.firstIndex(of: "final-en-US"))
        #expect(display.dropFirst(english + 1).first { $0.hasPrefix("partial-") } == "partial-en-US")
        #expect(display.last == "final-ja-JP")
    }
    #expect(events.texts.withLock { $0.contains("final-ja-JP") })
}

@Test func reselectingTheSameCaptionRevisionRejectsEarlierReaders() {
    let projection = CaptionProjection(segments: 2)
    projection.select("")
    let original = projection.selection
    projection.select(nil)
    projection.select("")
    #expect(projection.receive("hidden speech", final: true, window: original.at(0)) == nil)
    #expect(projection.failure(for: original, stop: CaptureStop()) == nil)
    #expect(projection.receive("visible", final: false, window: projection.selection)?.revision == "")
}

@Test func resumingAutomaticDraftCaptionsRejectsOlderWindowsEvenWithoutAnOverride() {
    let projection = CaptionProjection(segments: 2)
    let ja = Locale(identifier: "ja-JP")
    projection.select("old")
    let old = projection.selection
    projection.select(nil)
    let hidden = projection.selection
    projection.select("new")
    #expect(projection.receive("late", final: true, locale: ja, window: old) == nil)
    #expect(projection.receive("hidden", final: false, locale: ja, window: hidden) == nil)
    #expect(projection.receive("new", final: true, locale: ja, window: projection.selection)?.text == "new")
    projection.select("fixed", fixedCandidate: ja)
    #expect(projection.receive("late", final: true, locale: ja, window: old) == nil)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil))
func fixedCaptionSharingUsesOnlyTheRunningDraftLanguages() async throws {
    let draft = LiveCaptions(source: "mic", locale: Locale(identifier: "auto"), journal: nil,
                             segments: 1, target: "", stop: CaptureStop(),
                             detection: CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP"]))
    for _ in 0..<100 where draft.activeLocales?.first?.identifier(.bcp47) != "ja-JP" {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(draft.activeLocales?.first?.identifier(.bcp47) == "ja-JP")
    #expect(draft.activeLocales?.count == 1)
    await draft.finish()
    #expect(draft.activeLocales == nil)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil))
func reattachedAutomaticDraftSharesTheCurrentFixedCaptionLanguageWhenReady() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let journal = try SpeechJournal(url: url)
    let settings = RecordingOptions(source: .mic, microphone: "", externalEcho: false, subtitleLocale: "auto",
                                    subtitleSource: .mic, subtitleSegments: 1, translateTo: "",
                                    captionDetection: CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP"]))
    let session = CaptionSession(settings: settings, journal: journal)
    let revision = UUID().uuidString
    await session.change(CaptionChange(revision: revision, subtitleLocale: "ja-JP", subtitleSource: .mic))
    let japanese = Locale(identifier: "ja-JP"), english = Locale(identifier: "en-US")
    for index in 0..<2 {
        let range = try #require(CaptureInputs(source: .mic).active[.mic])
        let track = await session.attach(range)
        if index == 0 { track.language.adopted(japanese) }
        else { #expect(track.language.initial(in: [english, japanese], fallback: 0) == 1) }
        let draft = try #require(track.draft)
        let initial = draft.projection.selection
        #expect(initial.revision == revision)
        #expect(initial.fixed?.identifier(.bcp47) == "ja-JP")
        #expect(track.separateDisplay == nil)
        for _ in 0..<100 where draft.activeLocales?.first?.identifier(.bcp47) != "ja-JP" || track.separateDisplay != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(draft.activeLocales?.first?.identifier(.bcp47) == "ja-JP")
        #expect(track.separateDisplay == nil)
        #expect(draft.projection.selection == initial)
        await session.detach(.mic)
        await draft.finish()
    }
    try journal.finish()
}

@Test func confidenceUsesOnlyTimedSpeech() {
    var word = AttributedString("Hello")
    word.audioTimeRange = CMTimeRange(start: .zero, duration: CMTime(value: 9, timescale: 10))
    word.transcriptionConfidence = 0.95
    var evidence = SpeechEvidence()
    evidence.add(word + AttributedString("!"))
    #expect(evidence.hasConfidence && !evidence.hasLanguageEvidence)
    evidence.add(word)
    #expect(!evidence.needsRetry(duration: 2))
}

@Test func automaticCaptionsDoNotShareTerminatedDraft() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let journal = try SpeechJournal(url: url)
    let settings = RecordingOptions(source: .mic, microphone: "", externalEcho: false, subtitleLocale: "auto",
                                    subtitleSource: nil, subtitleSegments: 1, translateTo: "",
                                    captionDetection: CaptionDetection(preferred: "ja-JP", candidates: ["zxx"]))
    let range = try #require(CaptureInputs(source: .mic).active[.mic])
    let track = TrackCaptions(range: range, settings: settings, journal: journal)
    let draft = try #require(track.draft)
    await draft.finish()
    track.select(CaptionChange(revision: UUID().uuidString, subtitleLocale: "auto", subtitleSource: .mic),
                 automaticCandidates: [Locale(identifier: "ja-JP")])
    #expect(track.separateDisplay != nil)
    try journal.finish()
}

@Test func selectionKeepsCompleteResultsFromOneLanguage() throws {
    let range = CMTimeRange(start: .zero, duration: CMTime(value: 2, timescale: 1))
    let line = try SpeechSpan("こんにちは。", range: range, offset: 20)
    let other = try SpeechSpan("Hello.", range: range, offset: 20)
    var japanese = BatchCandidate(lines: [line])
    var english = BatchCandidate(lines: [other])
    #expect(BatchCandidate.select([japanese, english]).fallbackCount == 1)
    #expect(BatchCandidate.select([BatchCandidate(), english]).output == 1)
    english.evidence.add(duration: 0.5, confidence: 0.99)
    #expect(BatchCandidate.select([japanese, english]).output == 0)
    let rescued = BatchCandidate.select([BatchCandidate(), english, japanese])
    #expect(rescued.output == 1)
    #expect(rescued.next == 0)
    for _ in 0..<3 {
        japanese.evidence.add(duration: 1, confidence: 0.6)
        english.evidence.add(duration: 1, confidence: 0.95)
    }
    let candidates = [japanese, english, BatchCandidate()]
    let selected = BatchCandidate.select(candidates)
    #expect(selected.fallbackCount == 0)
    #expect(selected.next == 1)
    #expect(candidates[selected.output].lines.map(\.text) == ["Hello."])
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil && ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil),
      arguments: [["ja-JP"], ["ja-JP", "en-US"]])
func queuedSpeechKeepsTheDisplayRevisionAtSubmission(locales: [String]) async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let stream = AsyncStream<LiveCaptions.Packet>.makeStream()
    let projection = CaptionProjection(segments: 1)
    let ja = Locale(identifier: "ja-JP")
    projection.select("same")
    let old = projection.selection
    projection.select(nil)
    let hidden = projection.selection
    projection.select("same", fixedCandidate: ja)
    for display in [old, hidden, projection.selection] {
        file.framePosition = 0
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.processingFormat.sampleRate * 1.8)))
        try file.read(into: buffer)
        stream.continuation.yield(.init(buffer, display: display))
    }
    stream.continuation.finish()
    let saved = Captions(), shown = Captions()
    let detection = CaptionDetection(preferred: "ja-JP", candidates: locales)
    try await LiveCaptions.recognize(stream.stream, locale: ja, detection: detection, projection: projection, confirmed: { text, _, _ in
        saved.texts.withLock { $0.append(text) }
    }) { text, final, locale, window in
        if final, let line = projection.receive(text, final: true, locale: locale, window: window) {
            shown.texts.withLock { $0.append(line.text) }
        }
    }
    #expect(saved.texts.withLock { $0.joined().components(separatedBy: "こんにちは").count } == 4)
    #expect(shown.texts.withLock { $0.joined().components(separatedBy: "こんにちは").count } == 2)
}

@Test(arguments: [true, false]) func optionalReplayYieldsToTheDraft(hidden: Bool) async {
    let projection = CaptionProjection(segments: 1)
    projection.select("visible")
    let window = projection.selection
    let started = AsyncStream<Void>.makeStream()
    let blocked = AsyncStream<Void>.makeStream()
    let reports = Atomic(0)
    let replay = Task {
        await projection.replay(for: window, stop: CaptureStop(), onBacklog: {
            reports.wrappingAdd(1, ordering: .relaxed)
        }) {
            started.continuation.finish()
            for await _ in blocked.stream {}
            return SpeechEvidence()
        }
    }
    for await _ in started.stream {}
    if hidden { projection.select(nil) }
    else { projection.updateBacklog(remaining: LiveCaptions.capacity / 2 - 1) }
    #expect(await replay.value == nil)
    blocked.continuation.finish()
    #expect(reports.load(ordering: .relaxed) == (hidden ? 0 : 1))
    _ = await projection.replay(for: window, stop: CaptureStop()) {
        Issue.record("Started replay with no display or a backlogged draft")
        return SpeechEvidence()
    }
}

@Test func aCaptionChangeDoesNotCancelTheDraftLanguageCheck() async {
    let projection = CaptionProjection(segments: 1)
    projection.select("visible")
    let result = await projection.replay(for: nil, stop: CaptureStop()) {
        projection.select(nil)
        return SpeechEvidence()
    }
    #expect(result != nil)
}

@Test func resumedDisplayChecksTheCurrentRevisionAndCandidateList() {
    let projection = CaptionProjection(segments: 1)
    let english = Locale(identifier: "en-US")
    projection.select("same")
    let initial = projection.selection
    projection.select("same", fixedCandidate: english)
    projection.resolveAutomatic(initial, draft: "ja-JP", candidates: [english])
    #expect(projection.selection.fixed == english)
    projection.select("resumed")
    projection.resolveAutomatic(projection.selection, draft: "ja-JP", candidates: [english])
    #expect(projection.selection == .hidden)
}

@Test func displayFailureReplacesOnlyTheCurrentPreview() {
    let projection = CaptionProjection(segments: 2)
    let stop = CaptureStop()
    let english = Locale(identifier: "en-US")
    projection.select("fixed", fixedCandidate: english)
    let window = projection.selection
    _ = projection.receive("old", final: true, locale: english, window: window)
    let failure = projection.failure(for: window, stop: stop)
    #expect(failure?.revision == "fixed")
    #expect(failure?.text.hasPrefix("字幕を表示できません") == true)
    projection.select("new")
    #expect(projection.failure(for: window, stop: stop) == nil)
    stop.request()
    #expect(projection.failure(for: projection.selection, stop: stop) == nil)
}

private func interval(_ path: String, display: CaptionProjection.Selection,
                      lastSecond: CaptionProjection.Selection? = nil, seconds: Double = 20) throws -> AsyncStream<LiveCaptions.Packet> {
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let stream = AsyncStream<LiveCaptions.Packet>.makeStream()
    var frames = Int(file.processingFormat.sampleRate * seconds)
    while frames > 0 {
        if file.framePosition == file.length { file.framePosition = 0 }
        let packet = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(min(4096, frames))))
        try file.read(into: packet)
        try #require(packet.frameLength > 0)
        let selection = frames <= Int(file.processingFormat.sampleRate) ? lastSecond ?? display : display
        frames -= Int(packet.frameLength)
        stream.continuation.yield(.init(packet, display: selection))
    }
    stream.continuation.finish()
    return stream.stream
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil && ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil),
      arguments: [false, true])
func captionChangesPreserveDraftBoundaries(automatic: Bool) async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let japanese = Locale(identifier: "ja-JP")
    let detection = CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP", "en-US"])
    func transcribe(changing: Bool) async throws -> [Int] {
        let projection = CaptionProjection(segments: 1)
        projection.select("visible")
        let input = try interval(path, display: projection.selection, lastSecond: changing ? .hidden : nil, seconds: 24)
        if changing { projection.select(nil) }
        let starts = Mutex<[Int]>([])
        let saved = Mutex<[TranscriptLine]>([])
        try await LiveCaptions.recognize(input, locale: japanese, detection: automatic ? detection : nil,
                                         projection: projection, prepared: { _, frame in starts.withLock { $0.append(frame) } },
                                         confirmed: { text, start, end in
            saved.withLock { $0.append(TranscriptLine(startMs: start, endMs: end, source: "mic", text: text)) }
        }) { _, _, _, _ in }
        let lines = saved.withLock { $0 }
        #expect(lines.map(\.text).joined().contains("こんにちは"))
        #expect((lines.last?.endMs ?? 0) > 20_000)
        return starts.withLock { $0 }
    }
    let baseline = try await transcribe(changing: false)
    let changed = try await transcribe(changing: true)
    #expect(baseline.count == (automatic ? 2 : 1))
    #expect(changed == baseline)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil && ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil),
      arguments: [true, false])
func togglingCaptionsWithoutAudioResetsOnlyDisplayEvidence(automaticDraft: Bool) async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let japanese = Locale(identifier: "ja-JP"), english = Locale(identifier: "en-US")
    let language = CaptionLanguage()
    language.adopted(english)
    let detection = CaptionDetection(preferred: "en-US", candidates: ["en-US", "ja-JP"])
    let projection = CaptionProjection(segments: 1)
    projection.select("first")
    let last = CaptionProjection.Selection(revision: "second", fixed: nil, automatic: false)
    let samples = try interval(path, display: projection.selection, lastSecond: last)
    try await LiveCaptions.recognize(samples, locale: english, detection: detection,
                                     projection: projection, displayOnly: !automaticDraft, language: language, prepared: { _, _ in
        projection.select(nil)
        projection.select(last)
    }) { _, _, _, _ in }
    #expect(projection.selection == last)
    #expect(language.initial(in: [english, japanese], fallback: 0) == (automaticDraft ? 1 : 0))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil && ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil))
func aLateCaptionDoesNotHoldTheNextDraftInterval() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let projection = CaptionProjection(segments: 2)
    let english = Locale(identifier: "en-US")
    projection.select("visible", fixedCandidate: english)
    let input = AsyncStream<LiveCaptions.Packet>.makeStream()
    for await packet in try interval(path, display: .hidden, seconds: 4) { input.continuation.yield(packet) }
    for await packet in try interval(path, display: projection.selection, seconds: 20) { input.continuation.yield(packet) }
    input.continuation.finish()

    let entered = Atomic(false), checked = Atomic(false)
    let captionStarted = DispatchSemaphore(value: 0), nextDraft = DispatchSemaphore(value: 0)
    let retired = Atomic(false)
    let detection = CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP", "en-US"])
    try await LiveCaptions.recognize(input.stream, locale: Locale(identifier: "ja-JP"), detection: detection,
                                     projection: projection, prepared: { format, frame in
        if frame >= Int(format.sampleRate * SpeechWindow.seconds) { nextDraft.signal() }
    }, confirmed: { _, _, end in
        if end > 12_000 && !checked.exchange(true, ordering: .relaxed) {
            #expect(captionStarted.wait(timeout: .now() + 5) == .success)
        }
    }) { _, _, _, window in
        guard window.revision == "visible", !entered.exchange(true, ordering: .relaxed) else { return }
        captionStarted.signal()
        #expect(nextDraft.wait(timeout: .now() + 5) == .success)
        #expect(!Task.isCancelled)
        #expect(projection.receive("last words", final: true, locale: english, window: window)?.text == "last words")
        retired.store(true, ordering: .releasing)
    }
    #expect(checked.load(ordering: .relaxed) == true)
    for _ in 0..<200 where !retired.load(ordering: .acquiring) { try await Task.sleep(for: .milliseconds(10)) }
    #expect(retired.load(ordering: .acquiring) == true)
}

@Test(arguments: [true, false])
func captionDeliveryWaitsForInputAndCurrentCaptionAcknowledgements(inputFirst: Bool) async throws {
    let range = try #require(CaptureInputs(source: .mic).active[.mic])
    let projection = CaptionProjection(segments: 1)
    let sent = Captions()
    projection.select("old")
    let old = try #require(projection.failure(stop: range.stop))
    range.captions.submit(old, projection: projection) { Issue.record("Sent obsolete preview") }
    range.captions.changing(true)
    projection.select("current")
    let failure = try #require(projection.failure(stop: range.stop))
    range.captions.submit(failure, projection: projection) {
        sent.texts.withLock { $0.append(failure.revision) }
    }
    if inputFirst { range.captions.activate() } else { range.captions.changing(false) }
    #expect(sent.texts.withLock { $0.isEmpty })
    if inputFirst { range.captions.changing(false) } else { range.captions.activate() }
    for _ in 0..<100 where sent.texts.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(10)) }
    #expect(sent.texts.withLock { $0 } == ["current"])
}

@Test func parallelOverflowImmediatelyRevokesBothTasksAndReportsOnce() async throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
    buffer.frameLength = buffer.frameCapacity
    let channel = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let reader = Task<SpeechEvidence, Error> { try await Task.sleep(for: .seconds(5)); return SpeechEvidence() }
    let reports = Atomic(0)
    let secondary = LiveCaptions.Secondary(input: channel.continuation, reader: reader, reportFailure: {
        reports.wrappingAdd(1, ordering: .relaxed)
    }) {}
    defer { secondary.cancel() }
    for _ in 0..<3 { secondary.submit(AnalyzerInput(buffer: buffer)) }
    #expect(reader.isCancelled && secondary.analysis.isCancelled)
    #expect(reports.load(ordering: .relaxed) == 1)
    secondary.cancel(.abandoned)
    _ = await secondary.analysis.result
    #expect(reports.load(ordering: .relaxed) == 1)
}

@Test(arguments: ["replacement", "busy", "pressure", "stopped", "deadline"]) func finishingCaptionsRetireOnReplacementOrPressure(mode: String) async {
    let projection = CaptionProjection(segments: 1)
    projection.select("first")
    let channel = AsyncStream<AnalyzerInput>.makeStream()
    let reader = Task<SpeechEvidence, Error> { try await Task.sleep(for: LiveCaptions.drainTimeout * 2); return SpeechEvidence() }
    let reports = Atomic(0)
    let secondary = LiveCaptions.Secondary(input: channel.continuation, reader: reader, reportFailure: {
        reports.wrappingAdd(1, ordering: .relaxed)
    }) {}
    let stop = CaptureStop()
    if mode == "busy" { projection.updateBacklog(remaining: 0) }
    if mode == "stopped" { stop.request() }
    projection.finishDisplay(secondary, for: projection.selection, stop: stop)
    if mode == "pressure" { projection.updateBacklog(remaining: 0) }
    if mode == "replacement" {
        #expect(!reader.isCancelled)
        projection.select("replacement")
    }
    _ = await secondary.analysis.result
    let expected = mode == "replacement" || mode == "stopped" ? 0 : 1
    for _ in 0..<100 where reports.load(ordering: .acquiring) < expected { try? await Task.sleep(for: .milliseconds(10)) }
    #expect(reader.isCancelled && secondary.analysis.isCancelled)
    #expect(reports.load(ordering: .relaxed) == expected)
}

@Test(arguments: [true, false]) func backlogAfterSecondaryCompletionDoesNotReportAgain(succeeded: Bool) async {
    let reports = Atomic(0)
    let channel = AsyncStream<AnalyzerInput>.makeStream()
    let reader = Task<SpeechEvidence, Error> { SpeechEvidence() }
    let secondary = LiveCaptions.Secondary(input: channel.continuation, reader: reader, reportFailure: {
        reports.wrappingAdd(1, ordering: .relaxed)
    }) {
        if !succeeded { throw NativeError("analysis failed") }
    }
    _ = await secondary.analysis.result
    let projection = CaptionProjection(segments: 1)
    projection.select("visible")
    projection.updateBacklog(remaining: 0)
    _ = await secondary.score(projection: projection, window: projection.selection, stop: CaptureStop())
    #expect(reports.load(ordering: .relaxed) == (succeeded ? 0 : 1))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil))
func closingFixedCaptionsKeepsTheParallelScoreForTheNextDraftInterval() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"])
    let english = Locale(identifier: "en-US"), japanese = Locale(identifier: "ja-JP")
    let projection = CaptionProjection(segments: 1)
    projection.select("english", fixedCandidate: english)
    let detection = CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP", "en-US"])
    let language = CaptionLanguage()
    try await LiveCaptions.recognize(interval(path, display: projection.selection), locale: japanese, detection: detection, projection: projection,
                                     language: language) { _, final, locale, _ in
        if final && locale == english { projection.select(nil) }
    }
    #expect(projection.selection == .hidden)
    #expect(language.initial(in: [japanese, english], fallback: 0) == 1)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil && ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil),
      arguments: [true, false])
func automaticDisplayKeepsLanguageWhenReplayIsUnavailable(backlogged: Bool) async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let english = Locale(identifier: "en-US"), japanese = Locale(identifier: "ja-JP")
    let projection = CaptionProjection(segments: 1)
    let detection = CaptionDetection(preferred: "en-US", candidates: ["en-US", "ja-JP"])
    projection.select("auto")
    if backlogged { projection.updateBacklog(remaining: 0) }
    let language = CaptionLanguage()
    language.adopted(english)
    try await LiveCaptions.recognize(interval(path, display: projection.selection), locale: japanese, detection: detection,
                                     projection: projection, displayOnly: true, language: language) { _, _, _, _ in }
    #expect(language.initial(in: [japanese, english], fallback: 0) == (backlogged ? 1 : 0))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil), arguments: [true, false])
func standaloneOverflowReplacesStaleCaptionWithoutDraftFinish(pending: Bool) async throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
    buffer.frameLength = buffer.frameCapacity
    try #require(buffer.floatChannelData)[0].update(repeating: 0, count: 512)
    let gate = DispatchSemaphore(value: 0)
    let japanese = Locale(identifier: "ja-JP")
    let captions = LiveCaptions(source: "mic", locale: japanese, journal: nil, segments: 1, target: "", stop: CaptureStop()) {
        _ = gate.wait(timeout: .now() + 5)
    }
    captions.projection.select("visible")
    let old = try #require(captions.projection.receive("previous", final: true, locale: japanese))
    if pending {
        var waiting = LiveCaptions.PendingDisplay()
        for _ in 0...LiveCaptions.capacity { waiting.append(buffer) }
        waiting.transfer(to: captions)
    } else {
        for _ in 0...LiveCaptions.capacity { captions.submit(buffer) }
    }
    gate.signal()
    gate.signal()
    for _ in 0..<200 where captions.projection.matches(old) { try await Task.sleep(for: .milliseconds(20)) }
    #expect(captions.activeLocales == nil)
    #expect(captions.projection.selection.revision == "visible")
    #expect(!captions.projection.matches(old))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil), arguments: [true, false])
func closedDraftStopsSharingBeforeDrainingAcceptedSpeech(automatic: Bool) async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let journal = try SpeechJournal(url: url)
    let options = RecordingOptions(source: .mic, microphone: "", externalEcho: false, subtitleLocale: automatic ? "auto" : "ja-JP",
                                   subtitleSource: .mic, subtitleSegments: 1, translateTo: "",
                                   captionDetection: CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP", "en-US"]))
    let range = try #require(CaptureInputs(source: .mic).active[.mic])
    let gate = DispatchSemaphore(value: 0)
    let changes = Atomic(0)
    let draftLanguage = CaptionLanguage()
    let track = TrackCaptions(range: range, settings: options, journal: journal, language: draftLanguage,
                              resumeAutomatic: automatic ? nil : "resumed") {
        if changes.wrappingAdd(1, ordering: .relaxed).oldValue == 0 { _ = gate.wait(timeout: .now() + 5) }
    }
    let selection = CaptionChange(revision: "resumed", subtitleLocale: "auto", subtitleSource: .mic)
    if automatic { track.select(selection) }
    let draft = try #require(track.draft)
    for _ in 0..<200 where changes.load(ordering: .relaxed) == 0 { try await Task.sleep(for: .milliseconds(10)) }
    try #require(draft.activeLocales?.isEmpty == false)
    let speech = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: speech)
    track.submit(speech, captured: track.captureGeneration)
    let silence = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 512))
    silence.frameLength = silence.frameCapacity
    try #require(silence.floatChannelData)[0].update(repeating: 0, count: 512)
    for _ in 0..<LiveCaptions.capacity { track.submit(silence, captured: track.captureGeneration) }
    #expect(draft.activeLocales == nil)
    #expect(changes.load(ordering: .relaxed) >= 2)
    track.reconcile(selection)
    let replacement = try #require(track.separateDisplay)
    let japanese = Locale(identifier: "ja-JP"), english = Locale(identifier: "en-US")
    #expect(replacement.projection.selection.revision == "resumed")
    if automatic {
        #expect(replacement.activeLocales != nil)
        track.language.adopted(english)
        #expect(draftLanguage.initial(in: [japanese, english], fallback: 0) == 0)
    } else {
        #expect(replacement.activeLocales == nil)
        track.select(CaptionChange(revision: "new", subtitleLocale: "ja-JP", subtitleSource: .mic))
        #expect(replacement.projection.selection == .hidden)
        #expect(track.separateDisplay?.activeLocales != nil)
    }
    gate.signal()
    await draft.finish()
    if automatic {
        #expect(draftLanguage.initial(in: [japanese, english], fallback: 1) == 0)
        #expect(track.language.initial(in: [japanese, english], fallback: 0) == 1)
    }
    try journal.finish()
    let saved = try String(contentsOf: url, encoding: .utf8)
    #expect(saved.contains("こんにちは"))
    #expect(!saved.contains("\"count\""))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil),
      arguments: ["busy", "full", "hidden", "replaced", "stopped"])
func backlogCancelsTheReaderBeforeTheNextSameRevisionCaption(mode: String) async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"])
    let japanese = Locale(identifier: "ja-JP"), english = Locale(identifier: "en-US")
    let projection = CaptionProjection(segments: 2)
    projection.select("fixed", fixedCandidate: english)
    let gate = DispatchSemaphore(value: 0)
    let entered = Atomic(false), returned = Atomic(false)
    let failures = Captions()
    let stop = CaptureStop()
    let previous = try #require(projection.receive("previous", final: true, locale: english))
    let detection = CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP", "en-US"])
    try await LiveCaptions.recognize(interval(path, display: projection.selection), locale: japanese, detection: detection,
                                     projection: projection, stop: stop, displayFailed: { preview in
        failures.texts.withLock { $0.append(preview.revision) }
    }) { _, _, locale, window in
        guard locale == english, !entered.exchange(true, ordering: .relaxed) else { return }
        if mode == "hidden" { projection.select(nil) }
        if mode == "replaced" { projection.select("new") }
        if mode == "stopped" { stop.request() }
        projection.updateBacklog(remaining: mode == "full" ? 0 : LiveCaptions.capacity / 2 - 1)
        _ = gate.wait(timeout: .now() + 5)
        #expect(Task.isCancelled)
        #expect(projection.receive("late", final: true, locale: locale, window: window) == nil)
        returned.store(true, ordering: .releasing)
    }
    let readerStarted = entered.load(ordering: .relaxed)
    #expect(readerStarted)
    let visible = mode == "busy" || mode == "full"
    if visible { #expect(!projection.matches(previous)) }
    _ = projection.receive("new", final: true, locale: english)
    gate.signal()
    for _ in 0..<200 where !returned.load(ordering: .acquiring) { try await Task.sleep(for: .milliseconds(10)) }
    let readerReturned = returned.load(ordering: .acquiring)
    #expect(readerReturned)
    #expect(failures.texts.withLock { $0 } == (visible ? ["fixed"] : []))
    if visible { #expect(projection.receive("now", final: false, locale: english)?.text == "new\nnow") }
}

@Test func unavailableStandaloneLanguageUsesOnlyTheCaptionChannel() async throws {
    let captions = LiveCaptions(source: "mic", locale: Locale(identifier: "zxx"), journal: nil, segments: 1,
                                target: "", stop: CaptureStop(), initialRevision: "standalone")
    for _ in 0..<200 where captions.activeLocales != nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(captions.activeLocales == nil)
    #expect(captions.projection.selection.revision == "standalone")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil))
func cancellingRecognitionReachesTheFinalReader() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let samples = try interval(path, display: .hidden)
    let started = AsyncStream<Void>.makeStream()
    let release = DispatchSemaphore(value: 0)
    let entered = Atomic(false)
    let recognition = Task {
        defer { started.continuation.finish() }
        try await LiveCaptions.recognize(samples, locale: Locale(identifier: "ja-JP"), confirmed: { _, _, _ in
            guard !entered.exchange(true, ordering: .relaxed) else { return }
            started.continuation.finish()
            _ = release.wait(timeout: .now() + 5)
            #expect(Task.isCancelled)
        }) { _, _, _, _ in }
    }
    for await _ in started.stream {}
    recognition.cancel()
    release.signal()
    _ = await recognition.result
    let readerStarted = entered.load(ordering: .relaxed)
    #expect(readerStarted)
}

@Test func stoppedRecognitionNeverStartsLanguageReplay() async {
    let projection = CaptionProjection(segments: 1)
    projection.select("visible")
    let stop = CaptureStop()
    stop.request()
    for selection in [nil, projection.selection] {
        _ = await projection.replay(for: selection, stop: stop) {
            Issue.record("Started a language check after stop")
            return SpeechEvidence()
        }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil && ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] != nil),
      arguments: [true, false])
func writerDelayPreservesCaptionVisibilityAtCapture(visible: Bool) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("speech.ndjson")
    let journal = try SpeechJournal(url: url)
    let options = RecordingOptions(source: .mic, microphone: "", externalEcho: false, subtitleLocale: "auto",
                                   subtitleSource: nil, subtitleSegments: 1, translateTo: "",
                                   captionDetection: CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP", "en-US"]))
    let range = try #require(CaptureInputs(source: .mic).active[.mic])
    let captions = TrackCaptions(range: range, settings: options, journal: journal)
    let draft = try #require(captions.draft)
    let change = CaptionChange(revision: UUID().uuidString, subtitleLocale: "ja-JP", subtitleSource: .mic)
    let queue = DispatchQueue(label: "test.suspended.writer")
    let writer = RecordingTrack(dir.appendingPathComponent("mic").path, queue: queue, captions: captions)
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let format = file.processingFormat
    let audio = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * 4.1)))
    try file.read(into: audio)
    let silence = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate / 2)))
    silence.frameLength = silence.frameCapacity
    let channels = try #require(silence.floatChannelData)
    for i in 0..<Int(format.channelCount) { channels[i].update(repeating: 0, count: Int(silence.frameLength)) }
    if visible { captions.select(change) }
    queue.suspend()
    writer.receive(audio.audioBufferList, format: format, time: 1)
    for index in 0..<6 {
        writer.receive(silence.audioBufferList, format: format, time: 5.1 + Double(index) / 2)
    }
    writer.receive(audio.audioBufferList, format: format, time: 8.1)
    if !visible { captions.select(change) }
    queue.resume()
    #expect(writer.finish().received)
    for _ in 0..<200 {
        if try !Data(contentsOf: url).isEmpty { break }
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(try !Data(contentsOf: url).isEmpty)
    #expect((draft.projection.latest?.revision == change.revision) == visible)
    range.stop.request()
    await draft.finish()
    try journal.finish()
    #expect(try String(contentsOf: url, encoding: .utf8).contains("こんにちは"))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil))
func soleAutomaticDisplayLanguageSurvivesReattachment() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let japanese = Locale(identifier: "ja-JP"), english = Locale(identifier: "en-US")
    let projection = CaptionProjection(segments: 1)
    projection.select("auto", automatic: true)
    let language = CaptionLanguage()
    let stream = AsyncStream<LiveCaptions.Packet>.makeStream()
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    stream.continuation.yield(.init(buffer, display: projection.selection))
    stream.continuation.finish()
    try await LiveCaptions.recognize(stream.stream, locale: japanese, projection: projection, language: language) { _, _, _, _ in }
    #expect(language.successor().initial(in: [english, japanese], fallback: 0) == 1)
}

@Test func adoptedLanguageSurvivesReattachmentBySourceAndLocale() async throws {
    let settings = RecordingOptions(source: .both, microphone: "", externalEcho: false, subtitleLocale: "auto",
                                    subtitleSource: .both, subtitleSegments: 1, translateTo: "")
    let session = CaptionSession(settings: settings, journal: nil)
    let inputs = CaptureInputs(source: .both)
    let mic = try #require(inputs.active[.mic])
    let system = try #require(inputs.active[.system])
    let ja = Locale(identifier: "ja-JP"), en = Locale(identifier: "en-US")
    let first = await session.attach(mic)
    first.language.adopted(en)
    await session.detach(.mic)
    let next = await session.attach(mic)
    let other = await session.attach(system)
    #expect(next.language.initial(in: [ja, en], fallback: 0) == 1)
    #expect(next.language.initial(in: [en, ja], fallback: 1) == 0)
    #expect(next.language.initial(in: [ja], fallback: 0) == 0)
    #expect(other.language.initial(in: [ja, en], fallback: 0) == 0)
    first.language.adopted(ja)
    #expect(next.language.initial(in: [ja, en], fallback: 1) == 0)
    next.language.adopted(en)
    #expect(first.language.initial(in: [ja, en], fallback: 1) == 0)
    next.language.adopted(ja)
    first.language.adopted(en)
    #expect(first.language.initial(in: [ja, en], fallback: 0) == 1)
    #expect(next.language.initial(in: [ja, en], fallback: 1) == 0)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil))
func automaticDraftHearsDiscreteMicrophoneInput() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 4))
    let format = AVAudioFormat(standardFormatWithSampleRate: file.processingFormat.sampleRate, channelLayout: layout)
    let mono = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096))
    let stream = AsyncStream<LiveCaptions.Packet>.makeStream()
    while file.framePosition < file.length {
        try file.read(into: mono)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: mono.frameLength))
        buffer.frameLength = mono.frameLength
        let channels = try #require(buffer.floatChannelData)
        channels[0].update(from: try #require(mono.floatChannelData)[0], count: Int(mono.frameLength))
        for channel in 1..<4 { channels[channel].update(repeating: 0, count: Int(mono.frameLength)) }
        stream.continuation.yield(.init(buffer))
    }
    stream.continuation.finish()
    let saved = Captions()
    let detection = CaptionDetection(preferred: "ja-JP", candidates: ["ja-JP", "en-US"])
    try await LiveCaptions.recognize(stream.stream, locale: Locale(identifier: "ja-JP"), detection: detection,
                                     confirmed: { text, _, _ in saved.texts.withLock { $0.append(text) } }) { _, _, _, _ in }
    #expect(saved.texts.withLock { $0.joined().contains("こんにちは") })
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil), arguments: [true, false])
func expiredAutomaticDisplayDrainsOnlyTheFixedDraft(stopped: Bool) async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let ja = Locale(identifier: "ja-JP"), en = Locale(identifier: "en-US")
    let projection = CaptionProjection(segments: 1)
    projection.select("auto", automatic: true)
    let language = CaptionLanguage()
    language.adopted(en)
    let stream = AsyncStream<LiveCaptions.Packet>.makeStream()
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    stream.continuation.yield(.init(buffer, display: projection.selection))
    stream.continuation.finish()
    let stop = CaptureStop()
    if stopped { stop.request() } else { projection.select(nil) }
    let saved = Captions()
    try await LiveCaptions.recognize(stream.stream, locale: ja, projection: projection, stop: stop, language: language,
                                     confirmed: { text, _, _ in saved.texts.withLock { $0.append(text) } }) { _, _, locale, _ in
        #expect(locale == ja)
    }
    #expect(language.initial(in: [ja, en], fallback: 0) == 1)
    #expect(saved.texts.withLock { $0.joined().contains("こんにちは") })
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"] != nil),
      arguments: ProcessInfo.processInfo.environment["DAHLIA_TEST_EN_CAF"] == nil ? [["ja-JP"]] : [["ja-JP"], ["ja-JP", "en-US"]])
func fixedDraftStartsWithoutWaitingForAutomaticDisplayReconciliation(candidates: [String]) async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DAHLIA_TEST_JA_CAF"])
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let journal = try SpeechJournal(url: url)
    let options = RecordingOptions(source: .mic, microphone: "", externalEcho: false, subtitleLocale: "ja-JP",
                                   subtitleSource: .mic, subtitleSegments: 1, translateTo: "",
                                   captionDetection: CaptionDetection(preferred: "ja-JP", candidates: candidates))
    let range = try #require(CaptureInputs(source: .mic).active[.mic])
    let track = TrackCaptions(range: range, settings: options, journal: journal, resumeAutomatic: "resumed")
    while file.framePosition < file.length {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096))
        try file.read(into: buffer)
        track.submit(buffer, captured: track.captureGeneration)
    }
    let silence = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096))
    silence.frameLength = silence.frameCapacity
    try #require(silence.floatChannelData)[0].update(repeating: 0, count: 4096)
    let trailingPackets = 14
    for _ in 0..<trailingPackets { track.submit(silence, captured: track.captureGeneration) }
    for _ in 0..<200 where try Data(contentsOf: url).isEmpty { try await Task.sleep(for: .milliseconds(20)) }
    #expect(try !Data(contentsOf: url).isEmpty)
    let shared = candidates.count == 1
    #expect(track.draft?.projection.selection.automatic == shared)
    if shared {
        for _ in trailingPackets..<LiveCaptions.capacity { track.submit(silence, captured: track.captureGeneration) }
    }
    let selection = CaptionChange(revision: "resumed", subtitleLocale: "auto", subtitleSource: .mic)
    track.reconcile(selection)
    #expect((track.separateDisplay == nil) == shared)
    #expect(track.draft?.projection.selection.revision == (shared ? "resumed" : nil))
    track.select(CaptionChange(revision: "off", subtitleLocale: "", subtitleSource: nil))
    #expect(track.separateDisplay == nil)
    track.select(CaptionChange(revision: "new", subtitleLocale: "auto", subtitleSource: .mic),
                 automaticCandidates: candidates.map { Locale(identifier: $0) })
    #expect((track.separateDisplay == nil) == shared)
    #expect(track.draft?.projection.selection.revision == (shared ? "new" : nil))
    track.detach()
    await track.draft?.finish()
    try journal.finish()
    let saved = try String(contentsOf: url, encoding: .utf8)
    #expect(saved.contains("こんにちは"))
    #expect(saved.contains("\"count\""))
}
