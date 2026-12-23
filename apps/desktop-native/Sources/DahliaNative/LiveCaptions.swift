@preconcurrency import AVFoundation
import Speech
import Synchronization
import Translation

struct CaptionRecognizer {
    let module: SpeechTranscriber
    let format: AVAudioFormat

    static func installed(for locale: Locale) async -> Self? {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
              await SpeechTranscriber.installedLocales.contains(supported) else { return nil }
        let module = SpeechTranscriber(locale: supported, preset: .timeIndexedProgressiveTranscription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { return nil }
        return Self(module: module, format: format)
    }
}

struct CaptionHistory {
    let limit: Int
    private var finalized: [String] = []

    init(limit: Int) { self.limit = min(5, max(1, limit)) }

    mutating func display(_ text: String, final: Bool) -> String {
        let line = String(text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(300))
        var lines = finalized
        if !line.isEmpty { lines.append(line) }
        lines = Array(lines.suffix(limit))
        if final { finalized = lines }
        return lines.joined(separator: "\n")
    }
}

final class CaptionProjection: Sendable {
    struct Preview: Sendable {
        let revision: String
        let text: String
    }

    private let state = Mutex<(revision: String, history: CaptionHistory)?>(nil)
    private let segments: Int

    init(segments: Int) { self.segments = segments }

    func select(_ revision: String?) {
        state.withLock { $0 = revision.map { ($0, CaptionHistory(limit: segments)) } }
    }

    func receive(_ text: String, final: Bool) -> Preview? {
        state.withLock { current in
            guard let revision = current?.revision, let line = current?.history.display(text, final: final) else { return nil }
            return Preview(revision: revision, text: line)
        }
    }
}

final class LiveCaptions: Sendable {
    private final class Input: Sendable { let sent = Atomic(false) }
    private final class Timing: Sendable { let offset = Atomic(0) }
    private let timing = Timing()
    private let stream = AsyncStream<AVAudioPCMBuffer>.makeStream(bufferingPolicy: .bufferingOldest(256))
    private let done = AsyncStream<Void>.makeStream()
    private let task: Task<Void, Never>
    private let projection: CaptionProjection
    private let source: String
    private let overflow = Atomic(false)

    init(source: String, locale: Locale, journal: SpeechJournal?, segments: Int, target: String, stop: CaptureStop) {
        self.source = source
        let projection = CaptionProjection(segments: segments)
        self.projection = projection
        let buffers = stream.stream
        let timing = self.timing
        let completion = done.continuation
        task = Task.detached(priority: .utility) {
            defer { completion.finish() }
            let input = AsyncStream<CaptionProjection.Preview>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let translation = Task {
                guard !target.isEmpty else { return }
                let language = locale.language
                let destination = Locale.Language(identifier: target)
                guard language.languageCode != destination.languageCode else { return }
                var session: TranslationSession?
                var checked = false
                for await preview in input.stream {
                    if !checked {
                        checked = true
                        if await CaptionLanguages.translationStatus(from: language, to: destination) == .installed {
                            session = TranslationSession(installedSource: language, target: destination)
                        }
                    }
                    let result = try? await session?.translate(preview.text).targetText
                    guard !Task.isCancelled else { return }
                    Self.publish(stop: stop, source: source, preview: preview, translation: result ?? "翻訳を利用できません。Mac の翻訳言語を確認してください。")
                }
            }
            defer { input.continuation.finish(); translation.cancel() }
            do {
                try await Self.recognize(buffers, locale: locale, confirmed: { text, start, end in
                    let offset = timing.offset.load(ordering: .acquiring)
                    do { try journal?.append(TranscriptLine(startMs: offset + start, endMs: offset + end, source: source, text: text)) }
                    catch { Self.warn(source: source) }
                }) { text, final in
                    guard let preview = projection.receive(text, final: final) else { return }
                    Self.publish(stop: stop, source: source, preview: preview)
                    if !target.isEmpty && !preview.text.isEmpty { input.continuation.yield(preview) }
                }
            } catch {
                guard !Task.isCancelled else { return }
                if let preview = projection.receive("字幕を表示できません。録音後に文字起こしをお試しください。", final: false) {
                    Self.publish(stop: stop, source: source, preview: preview)
                }
                if journal != nil { Self.warn(source: source) }
            }
        }
    }

    deinit {
        stream.continuation.finish()
        task.cancel()
    }

    func display(_ revision: String?) { projection.select(revision) }

    func align(start: Double, origin: Double) {
        guard let offset = Int(exactly: ((start - origin) * 1000).rounded()), offset >= 0, offset < Int.max / 2 else {
            overflow.store(true, ordering: .relaxed)
            stream.continuation.finish()
            return
        }
        timing.offset.store(offset, ordering: .releasing)
    }

    func submit(_ buffer: AVAudioPCMBuffer) {
        if case .dropped = stream.continuation.yield(buffer) {
            overflow.store(true, ordering: .relaxed)
            stream.continuation.finish()
        }
    }

    func finish() async {
        stream.continuation.finish()
        let timeout = Task { [done] in
            try await Task.sleep(for: .seconds(8))
            done.continuation.yield(())
        }
        defer { timeout.cancel() }
        for await _ in done.stream {
            task.cancel()
            Self.warn(source: source)
            return
        }
        if overflow.load(ordering: .relaxed) { Self.warn(source: source) }
    }

    private static func warn(source: String) {
        RecordingOutput.send(["source": source, "speechWarning": "ライブ認識が途中で止まりました。録音後の文字起こしでご確認ください。"])
    }

    private static func publish(stop: CaptureStop, source: String, preview: CaptionProjection.Preview, translation: String? = nil) {
        var event = ["source": source, "text": preview.text, "revision": preview.revision]
        event["translation"] = translation
        RecordingOutput.preview(event, stop: stop)
    }

    static func recognize(
        _ buffers: AsyncStream<AVAudioPCMBuffer>, locale: Locale,
        prepared: @Sendable (AVAudioFormat) -> Void = { _ in },
        confirmed: @Sendable @escaping (String, Int, Int) -> Void = { _, _, _ in },
        receive: @Sendable @escaping (String, Bool) -> Void
    ) async throws {
        guard let recognizer = await CaptionRecognizer.installed(for: locale) else { throw NativeError("字幕用の言語を利用できません。") }
        let module = recognizer.module
        let format = recognizer.format
        let analyzer = SpeechAnalyzer(modules: [module])
        let input = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(256))
        try await analyzer.start(inputSequence: input.stream)
        prepared(format)
        let results = Task {
            for try await result in module.results {
                try Task.checkCancellation()
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if result.isFinal, !text.isEmpty,
                   let start = Int(exactly: (result.range.start.seconds * 1000).rounded()),
                   let end = Int(exactly: (result.range.end.seconds * 1000).rounded()) {
                    confirmed(text, start, end)
                }
                receive(text, result.isFinal)
            }
        }
        defer { input.continuation.finish(); results.cancel() }
        var converter: AVAudioConverter?
        for await buffer in buffers {
            if converter == nil { converter = AVAudioConverter(from: buffer.format, to: format) }
            guard let converter, converter.inputFormat == buffer.format else { throw NativeError("字幕用の音声形式を確認してください。") }
            let frames = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)
            guard let capacity = AVAudioFrameCount(exactly: frames),
                  let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { throw NativeError("音声を変換できません。") }
            let packet = Input()
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if packet.sent.exchange(true, ordering: .relaxed) {
                    status.pointee = .noDataNow
                    return nil
                }
                status.pointee = .haveData
                return buffer
            }
            if let error { throw error }
            if output.frameLength > 0, case .dropped = input.continuation.yield(AnalyzerInput(buffer: output)) {
                throw NativeError("ライブ認識が追いつきません。")
            }
        }
        input.continuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        try await results.value
    }
}
