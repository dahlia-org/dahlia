@preconcurrency import AVFoundation
import Speech
import Synchronization
import Translation

struct CaptionRecognizer {
    let module: SpeechTranscriber
    let format: AVAudioFormat
    let installed: [Locale]

    static func installed(for locale: Locale) async -> Self? {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return nil }
        let installed = await SpeechTranscriber.installedLocales
        guard installed.contains(supported) else { return nil }
        let module = SpeechTranscriber(locale: supported, preset: .timeIndexedProgressiveTranscription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { return nil }
        return Self(module: module, format: format, installed: Array(installed))
    }
}

struct CaptionLine: Codable, Equatable, Sendable {
    let text: String
    var partial: Bool
    var translation: String?
    var translationFailed: Bool?
}

struct CaptionHistory {
    struct Entry: Equatable, Sendable {
        let id: UUID
        let start: Int
        var line: CaptionLine
    }

    let limit: Int
    private var history: [Entry] = []
    var entries: [Entry] { Array(history.suffix(limit)) }
    private(set) var latestStart = 0

    init(limit: Int) { self.limit = min(5, max(1, limit)) }

    mutating func display(_ text: String, final: Bool, start: Int) {
        let lines = text.suffix(300).split(separator: "\n").suffix(limit)
        var previous: [Entry] = []
        if start >= latestStart {
            if start == latestStart { previous = history.filter { $0.line.partial } }
            history.removeAll { $0.line.partial }
            latestStart = start
        }
        let index = history.firstIndex { $0.start > start } ?? history.endIndex
        let added = lines.enumerated().map { offset, value in
            // A longer prefix can reverse the meaning ("can" → "can't").
            if offset < previous.count, previous[offset].line.text == value {
                var prior = previous[offset]
                prior.line.partial = !final
                return prior
            }
            return Entry(id: UUID(), start: start, line: CaptionLine(text: String(value), partial: !final))
        }
        history.insert(contentsOf: added, at: index)
        let confirmed = history.prefix { !$0.line.partial }.count
        if confirmed > limit { history.removeFirst(confirmed - limit) }
    }

    mutating func translate(_ entry: Entry, to translation: String?) -> Bool {
        guard let index = history.suffix(limit).firstIndex(where: { $0.id == entry.id }) else { return false }
        let text = translation?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let text, !text.isEmpty { history[index].line.translation = text }
        else { history[index].line.translationFailed = true }
        return true
    }
}

final class CaptionProjection: Sendable {
    struct Selection: Sendable, Equatable {
        static let hidden = Selection(revision: nil, fixed: nil, automatic: false)
        // Hiding and restoring one track can reuse the same settings revision.
        let id = UUID()
        let revision: String?
        let fixed: Locale?
        var automatic: Bool
        var startFrame: Int?

        func at(_ frame: Int) -> Self {
            var result = self
            result.startFrame = frame
            return result
        }
    }

    final class Preview: Sendable {
        let revision: String
        let entries: [CaptionHistory.Entry]
        var text: String { entries.map(\.line.text).joined(separator: "\n") }
        var nextTranslation: CaptionHistory.Entry? {
            entries.first { $0.line.translation == nil && $0.line.translationFailed != true }
        }
        let locale: Locale?

        init(revision: String, entries: [CaptionHistory.Entry], locale: Locale?) {
            self.revision = revision
            self.entries = entries
            self.locale = locale
        }
    }

    private struct State {
        let revision: String
        var window: Selection
        var history: CaptionHistory
        var preview: Preview?
    }

    private enum ReplayEvent: Sendable {
        case score(SpeechEvidence)
        case backlogged
    }

    private let state = Mutex<State?>(nil)
    private let pending = Mutex<(displayOnly: Bool, output: AsyncStream<ReplayEvent>.Continuation)?>(nil)
    private let finishing = Mutex<(reader: LiveCaptions.Secondary, window: Selection, deadline: Task<Void, Error>)?>(nil)
    private let backlogged = Atomic(false)
    private let segments: Int

    init(segments: Int) { self.segments = segments }

    func select(_ revision: String?, fixedCandidate: Locale? = nil, automatic: Bool = false) {
        select(Selection(revision: revision, fixed: fixedCandidate, automatic: automatic))
    }

    func select(_ window: Selection) {
        state.withLock { current in
            current = window.revision.map { State(revision: $0, window: window, history: CaptionHistory(limit: segments)) }
        }
        cancelPending(displayOnly: true)
        cancelFinishingDisplay()
    }

    func finishDisplay(_ reader: LiveCaptions.Secondary, for window: Selection, stop: CaptureStop) {
        cancelFinishingDisplay()
        let deadline = Task {
            try await Task.sleep(for: LiveCaptions.drainTimeout)
            reader.cancel(.abandoned)
        }
        finishing.withLock { $0 = (reader, window, deadline) }
        if Task.isCancelled || stop.stopped || window != selection {
            cancelFinishingDisplay()
        } else if backlogged.load(ordering: .acquiring) {
            takeFinishingDisplay()?.cancel(.abandoned)
        }
    }

    private func takeFinishingDisplay() -> LiveCaptions.Secondary? {
        let tail = finishing.withLock { current in
            defer { current = nil }
            return current
        }
        tail?.deadline.cancel()
        return tail?.reader
    }

    func cancelFinishingDisplay() { takeFinishingDisplay()?.cancel() }

    func drainDisplay(stop: CaptureStop) async {
        guard let tail = finishing.withLock({ $0 }) else { return }
        _ = await tail.reader.score(projection: self, window: tail.window, stop: stop)
    }

    func resolveAutomatic(_ initial: Selection, draft: String, candidates: [Locale]) {
        state.withLock { current in
            guard current?.window.id == initial.id else { return }
            if CaptionDetection.sharesFixedDraft(draft, candidates: candidates) { current?.window.automatic = true }
            else { current = nil }
        }
    }

    func cancelPending(displayOnly: Bool = false, backlog: Bool = false) {
        let work = pending.withLock { current -> AsyncStream<ReplayEvent>.Continuation? in
            if displayOnly && current?.displayOnly != true { return nil }
            defer { current = nil }
            return current?.output
        }
        if backlog { work?.yield(.backlogged) }
        work?.finish()
    }

    func updateBacklog(remaining: Int) {
        let busy = remaining < LiveCaptions.capacity / 2
        if !backlogged.exchange(busy, ordering: .acquiringAndReleasing), busy {
            cancelPending(backlog: true)
            if let reader = takeFinishingDisplay() { Task { reader.cancel(.abandoned) } }
        }
    }

    func replay(for window: Selection?, stop: CaptureStop, onBacklog: () -> Void = {},
                _ work: @escaping @Sendable () async throws -> SpeechEvidence) async -> SpeechEvidence? {
        let output = AsyncStream<ReplayEvent>.makeStream()
        pending.withLock { $0 = (window != nil, output.continuation) }
        defer { cancelPending() }
        guard !stop.stopped, !Task.isCancelled,
              window == nil || (window?.revision != nil && window == selection) else { return nil }
        if backlogged.load(ordering: .acquiring) {
            onBacklog()
            return nil
        }
        let task = Task {
            defer { output.continuation.finish() }
            guard !Task.isCancelled, !stop.stopped else { return }
            if let value = try? await work() { output.continuation.yield(.score(value)) }
        }
        defer { task.cancel() }
        for await result in output.stream {
            switch result {
            case .score(let score): return score
            case .backlogged: onBacklog(); return nil
            }
        }
        return nil
    }

    var selection: Selection {
        state.withLock { $0?.window ?? .hidden }
    }

    var latest: Preview? { state.withLock { $0?.preview } }

    func matches(_ preview: Preview) -> Bool { latest === preview }

    func failure(for window: Selection? = nil, stop: CaptureStop) -> Preview? {
        guard !Task.isCancelled, !stop.stopped else { return nil }
        return receive("字幕を表示できません。録音後に文字起こしをお試しください。", final: false, window: window)
    }

    func receive(_ text: String, final: Bool, locale: Locale? = nil, window: Selection? = nil) -> Preview? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard final || !text.isEmpty else { return nil }
        return state.withLock { current in
            guard !Task.isCancelled, var active = current else { return nil }
            if let window, active.window.id != window.id { return nil }
            if let locale, let fixed = active.window.fixed, fixed != locale { return nil }
            let start = window?.startFrame ?? active.history.latestStart
            if start < active.history.latestStart, !final || active.preview?.locale != locale { return nil }
            if active.preview?.locale != locale {
                active.history = CaptionHistory(limit: segments)
            }
            active.history.display(text, final: final, start: start)
            let entries = active.history.entries
            if active.preview?.entries == entries {
                current = active
                return nil
            }
            let preview = Preview(revision: active.revision, entries: entries, locale: locale)
            active.preview = preview
            current = active
            return preview
        }
    }

    func translated(_ entry: CaptionHistory.Entry, to translation: String?) -> Preview? {
        state.withLock { current in
            guard var active = current, active.history.translate(entry, to: translation) else { return nil }
            let preview = Preview(revision: active.revision, entries: active.history.entries, locale: active.preview?.locale)
            active.preview = preview
            current = active
            return preview
        }
    }
}

final class LiveCaptions: Sendable {
    struct Secondary: Sendable {
        enum End { case completed, failed, abandoned, cancelled }

        private final class Completion: Sendable {
            private let terminal = Mutex<End?>(nil)

            @discardableResult
            func claim(_ end: End, publish: () -> Void = {}) -> Bool {
                terminal.withLock { current in
                    guard current == nil else { return false }
                    current = end
                    publish()
                    return true
                }
            }
        }

        let input: AsyncStream<AnalyzerInput>.Continuation
        private let reader: Task<SpeechEvidence, Error>
        let analysis: Task<SpeechEvidence, Error>
        private let completion: Completion
        private let reportFailure: @Sendable () -> Void

        init(input: AsyncStream<AnalyzerInput>.Continuation, reader: Task<SpeechEvidence, Error>,
             reportFailure: @escaping @Sendable () -> Void, analyze: @escaping @Sendable () async throws -> Void) {
            self.input = input
            self.reader = reader
            self.reportFailure = reportFailure
            let completion = Completion()
            self.completion = completion
            analysis = Task {
                do {
                    try await analyze()
                    let score = try await reader.value
                    completion.claim(.completed)
                    return score
                } catch {
                    reader.cancel()
                    completion.claim(.failed, publish: reportFailure)
                    throw error
                }
            }
        }

        func cancel(_ reason: End = .cancelled) {
            guard completion.claim(reason) else { return }
            reader.cancel()
            analysis.cancel()
            input.finish()
            if reason != .cancelled { reportFailure() }
        }

        func submit(_ sample: AnalyzerInput) {
            if case .dropped = input.yield(sample) { cancel(.failed) }
        }

        func score(projection: CaptionProjection, window: CaptionProjection.Selection?, stop: CaptureStop) async -> SpeechEvidence? {
            guard !analysis.isCancelled else { return nil }
            return await projection.replay(for: window, stop: stop, onBacklog: { cancel(.abandoned) }) {
                try await analysis.value
            }
        }
    }

    struct PendingDisplay {
        private var buffers: [AVAudioPCMBuffer] = []
        private var overflowed = false

        mutating func append(_ buffer: AVAudioPCMBuffer) {
            guard !overflowed else { return }
            guard buffers.count < capacity else {
                overflowed = true
                buffers.removeAll()
                return
            }
            buffers.append(buffer)
        }

        func transfer(to display: LiveCaptions) {
            guard !overflowed else { return display.closeInput(dropped: display.projection.selection) }
            for buffer in buffers { display.submit(buffer) }
        }
    }

    struct Packet: Sendable {
        let audio: AVAudioPCMBuffer
        let display: CaptionProjection.Selection

        init(_ audio: AVAudioPCMBuffer, display: CaptionProjection.Selection = .hidden) {
            self.audio = audio
            self.display = display
        }
    }

    private struct LanguageUnavailable: Error {}
    private final class Input: Sendable { let sent = Atomic(false) }
    private final class RecognitionState: Sendable {
        let offset = Atomic(0)
        let locales = Mutex<[Locale]?>([])
        let dropped = Mutex<CaptionProjection.Selection?>(nil)
    }
    private let recognitionState = RecognitionState()

    static let capacity = 256
    static let drainTimeout: Duration = .seconds(8)
    private let stream = AsyncStream<Packet>.makeStream(bufferingPolicy: .bufferingOldest(capacity))
    private let done = AsyncStream<Void>.makeStream()
    private let task: Task<Void, Never>
    let projection: CaptionProjection
    private let warn: @Sendable () -> Void
    private let inputFailed: @Sendable () -> Void

    init(source: String, locale: Locale, journal: SpeechJournal?, segments: Int, target: String, stop: CaptureStop,
         delivery: CaptionDelivery = CaptionDelivery(active: true), language: CaptionLanguage = CaptionLanguage(), detection: CaptionDetection? = nil,
         initialRevision: String? = nil, displayDetection: CaptionDetection? = nil, onStateChange: @escaping @Sendable () -> Void = {}) {
        let warn: @Sendable () -> Void = {
            guard let journal else { return }
            journal.markIncomplete()
            RecordingOutput.send(["source": source, "speechWarning": "ライブ認識が途中で止まりました。録音後の文字起こしでご確認ください。"])
        }
        self.warn = warn
        let projection = CaptionProjection(segments: segments)
        if let initialRevision { projection.select(initialRevision) }
        let initialSelection = projection.selection
        self.projection = projection
        inputFailed = {
            guard journal != nil else { return }
            projection.select(nil)
            if !stop.stopped { onStateChange() }
        }
        let buffers = stream.stream
        let stopInput = stream.continuation
        let recognitionState = self.recognitionState
        let completion = done.continuation
        @Sendable func publish(_ preview: CaptionProjection.Preview) {
            delivery.submit(preview, projection: projection) {
                let event = CaptionEvent(source: source, revision: preview.revision, lines: preview.entries.map(\.line))
                RecordingOutput.send(event, unlessStopped: stop) { projection.matches(preview) }
            }
        }
        task = Task.detached(priority: .utility) {
            defer {
                recognitionState.locales.withLock { $0 = nil }
                stopInput.finish()
                completion.finish()
                if !stop.stopped { onStateChange() }
            }
            let input = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let translation = Task {
                guard !target.isEmpty else { return }
                let destination = Locale.Language(identifier: target)
                var session: TranslationSession?
                var checked: Locale.Language?
                for await _ in input.stream {
                    while !Task.isCancelled, let preview = projection.latest,
                          let language = preview.locale?.language, language.languageCode != destination.languageCode,
                          let entry = preview.nextTranslation {
                        if checked != language {
                            checked = language
                            session = nil
                            if await CaptionLanguages.translationStatus(from: language, to: destination) == .installed {
                                session = TranslationSession(installedSource: language, target: destination)
                            }
                        }
                        let result = try? await session?.translate(entry.line.text).targetText
                        guard !Task.isCancelled else { return }
                        if let updated = projection.translated(entry, to: result) {
                            publish(updated)
                        }
                    }
                }
            }
            defer { input.continuation.finish(); translation.cancel() }
            @Sendable func show(_ text: String, _ final: Bool, _ detected: Locale, window: CaptionProjection.Selection) {
                guard let preview = projection.receive(text, final: final, locale: detected, window: window) else { return }
                publish(preview)
                if !target.isEmpty { input.continuation.yield(()) }
            }
            do {
                try await Self.recognize(buffers, locale: locale, detection: detection, projection: projection, stop: stop,
                                         displayOnly: journal == nil, language: language, ready: { locales, installed in
                    if initialSelection.revision != nil, let displayDetection {
                        let catalog = SpeechLocaleCatalog(supported: installed, installed: installed)
                        let candidates = try? displayDetection.locales(in: catalog)
                        projection.resolveAutomatic(initialSelection, draft: locale.identifier(.bcp47), candidates: candidates ?? [])
                    }
                    recognitionState.locales.withLock { if $0 != nil { $0 = locales } }
                    onStateChange()
                }, displayFailed: { publish($0) }, confirmed: { text, start, end in
                    let offset = recognitionState.offset.load(ordering: .acquiring)
                    do { try journal?.append(TranscriptLine(startMs: offset + start, endMs: offset + end, source: source, text: text)) }
                    catch { warn() }
                }) { show($0, $1, $2, window: $3) }
                if let dropped = recognitionState.dropped.withLock({ $0 }),
                   let preview = projection.failure(for: dropped, stop: stop) {
                    publish(preview)
                }
            } catch {
                guard !Task.isCancelled else { return }
                if let preview = projection.failure(stop: stop) {
                    publish(preview)
                }
                guard let journal else { return }
                if error is LanguageUnavailable {
                    journal.markUnavailable()
                    RecordingOutput.send(["source": source, "speechWarning": "ライブ認識の言語を利用できません。録音後に文字起こしをお試しください。"])
                } else { warn() }
            }
        }
    }

    deinit {
        stream.continuation.finish()
        task.cancel()
    }

    var activeLocales: [Locale]? { recognitionState.locales.withLock { $0 } }

    private func closeInput(dropped: CaptionProjection.Selection? = nil) {
        recognitionState.locales.withLock { $0 = nil }
        if let dropped { recognitionState.dropped.withLock { $0 = dropped } }
        stream.continuation.finish()
        if dropped != nil { inputFailed() }
    }

    func align(start: Double, origin: Double) {
        guard let offset = Int(exactly: ((start - origin) * 1000).rounded()), offset >= 0, offset < Int.max / 2 else {
            closeInput(dropped: .hidden)
            return
        }
        recognitionState.offset.store(offset, ordering: .releasing)
    }

    func submit(_ buffer: AVAudioPCMBuffer, visible: Bool = true) {
        switch stream.continuation.yield(Packet(buffer, display: visible ? projection.selection : .hidden)) {
        case .enqueued(let remaining):
            projection.updateBacklog(remaining: remaining)
        case .dropped(let packet):
            closeInput(dropped: packet.display)
        default: break
        }
    }

    func finish() async {
        projection.select(nil)
        projection.cancelPending()
        closeInput()
        let timeout = Task { [done] in
            try await Task.sleep(for: Self.drainTimeout)
            done.continuation.yield(())
        }
        defer { timeout.cancel() }
        for await _ in done.stream {
            task.cancel()
            warn()
            return
        }
        if recognitionState.dropped.withLock({ $0 != nil }) { warn() }
    }

    static func recognize(
        _ buffers: AsyncStream<Packet>, locale: Locale, detection: CaptionDetection? = nil,
        projection: CaptionProjection = CaptionProjection(segments: 1), stop: CaptureStop = CaptureStop(),
        displayOnly: Bool = false, language: CaptionLanguage = CaptionLanguage(), ready: @Sendable ([Locale], [Locale]) -> Void = { _, _ in },
        displayFailed: @Sendable @escaping (CaptionProjection.Preview) -> Void = { _ in },
        prepared: @Sendable (AVAudioFormat, Int) -> Void = { _, _ in },
        confirmed: @Sendable @escaping (String, Int, Int) -> Void = { _, _, _ in },
        receive: @Sendable @escaping (String, Bool, Locale, CaptionProjection.Selection) -> Void
    ) async throws {
        let base: [Locale]
        do { base = try await detection?.locales() ?? [locale] }
        catch { throw LanguageUnavailable() }
        let modules: [SpeechTranscriber]
        let format: AVAudioFormat
        var preset = SpeechTranscriber.Preset.timeIndexedProgressiveTranscription
        preset.attributeOptions.insert(.transcriptionConfidence)
        if base.count == 2 {
            modules = base.map { SpeechTranscriber(locale: $0, preset: preset) }
            guard let common = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
                throw NativeError("字幕用の音声形式を確認してください。")
            }
            format = common
            ready(base, [])
        } else {
            guard let single = await CaptionRecognizer.installed(for: base[0]) else { throw LanguageUnavailable() }
            modules = [single.module]
            format = single.format
            ready(base, single.installed)
        }
        var iterator = buffers.makeAsyncIterator()
        var converter: AVAudioConverter?
        typealias Converted = (audio: AVAudioPCMBuffer, silent: Bool, display: CaptionProjection.Selection)
        func nextPacket() async throws -> Converted? {
            while let packet = await iterator.next() {
                let buffer = packet.audio
                if converter == nil { converter = AudioConverter.makeConverter(from: buffer.format, to: format) }
                guard let converter, converter.inputFormat == buffer.format else { throw NativeError("字幕用の音声形式を確認してください。") }
                let frames = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)
                guard let capacity = AVAudioFrameCount(exactly: frames),
                      let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { throw NativeError("音声を変換できません。") }
                let input = Input()
                var error: NSError?
                converter.convert(to: output, error: &error) { _, status in
                    if input.sent.exchange(true, ordering: .relaxed) {
                        status.pointee = .noDataNow
                        return nil
                    }
                    status.pointee = .haveData
                    return buffer
                }
                if let error { throw error }
                guard output.frameLength > 0 else { continue }
                return (output, base.count == 2 && AudioLevelCalculator.rootMeanSquares(in: output).max() == 0, packet.display)
            }
            return nil
        }

        var position = 0
        var started = false
        defer { projection.cancelFinishingDisplay() }
        let interval = Int(format.sampleRate * SpeechWindow.seconds)
        func resolved(_ captured: CaptionProjection.Selection) -> CaptionProjection.Selection {
            let selection = projection.selection
            return captured.id == selection.id ? selection : captured
        }
        while let first = try await nextPacket() {
            try Task.checkCancellation()
            if displayOnly && (stop.stopped || first.display.revision == nil || first.display != projection.selection) { return }
            if first.silent {
                position += Int(first.audio.frameLength)
                continue
            }
            let start = position
            let boundary = (start / interval + 1) * interval
            var audio = SpeechWindow(sampleRate: format.sampleRate)
            let required = language.initial(in: base, fallback: 0)
            let primary = started ? SpeechTranscriber(locale: base[required], preset: preset) : modules[required]
            let analyzer = SpeechAnalyzer(modules: [primary])
            let input = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(capacity))
            try await analyzer.start(inputSequence: input.stream)
            prepared(format, start)
            started = true

            let offset = Double(start) / format.sampleRate
            func read(_ module: SpeechTranscriber, locale: Locale, window: CaptionProjection.Selection,
                      primary: Bool) -> Task<SpeechEvidence, Error> {
                Task {
                    var score = SpeechEvidence()
                    for try await result in module.results {
                        try Task.checkCancellation()
                        let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                        if result.isFinal, !text.isEmpty {
                            if primary && !displayOnly {
                                let span = try SpeechSpan(text, range: result.range, offset: offset)
                                confirmed(text, span.startMs, span.endMs)
                                if detection != nil { language.adopted(locale) }
                            }
                            if (window.automatic || (displayOnly && detection != nil)), !stop.stopped, window == projection.selection {
                                language.adopted(locale)
                            }
                            if base.count == 2 { score.add(result.text) }
                        }
                        if window.fixed == nil || window.fixed == locale { receive(text, result.isFinal, locale, window.at(start)) }
                    }
                    return score
                }
            }
            func startDisplay(_ window: CaptionProjection.Selection, fromStart: Bool) -> Secondary? {
                guard window.revision != nil, window == projection.selection, !stop.stopped, !Task.isCancelled else { return nil }
                let shown = window.fixed ?? base[required]
                guard base.contains(shown), !fromStart || shown != base[required] else { return nil }
                let module = SpeechTranscriber(locale: shown, preset: preset)
                let reader = read(module, locale: shown, window: window, primary: false)
                let channel = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(capacity))
                return Secondary(input: channel.continuation, reader: reader, reportFailure: {
                    if let preview = projection.failure(for: window.at(start), stop: stop) { displayFailed(preview) }
                }) {
                    let other = SpeechAnalyzer(modules: [module])
                    guard let end = try await other.analyzeSequence(channel.stream) else {
                        throw NativeError("字幕の再認識が完了しませんでした。")
                    }
                    try await other.finalizeAndFinish(through: end)
                }
            }
            let primaryReader = read(primary, locale: base[required], window: resolved(first.display), primary: true)
            defer {
                primaryReader.cancel()
                input.continuation.finish()
            }
            var packet = first
            while true {
                let window = resolved(packet.display)
                let fromStart = position == start
                let secondary = startDisplay(window, fromStart: fromStart)
                var handedOff = false
                defer { if !handedOff { secondary?.cancel() } }
                let primaryScore = try await withTaskCancellationHandler { () async throws -> SpeechEvidence? in
                    while true {
                        let sample = AnalyzerInput(buffer: packet.audio)
                        if base.count == 2 { audio.append(sample, at: position, silent: packet.silent) }
                        if case .dropped = input.continuation.yield(sample) {
                            throw NativeError("ライブ認識が追いつきません。")
                        }
                        secondary?.submit(sample)
                        position += Int(packet.audio.frameLength)
                        if base.count == 2 && position >= boundary { break }
                        guard let next = try await nextPacket() else { break }
                        packet = next
                        if next.display.id != window.id { return nil }
                    }
                    try Task.checkCancellation()
                    input.continuation.finish()
                    secondary?.input.finish()
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                    return try await primaryReader.value
                } onCancel: {
                    secondary?.cancel()
                    primaryReader.cancel()
                }
                guard let primaryScore else {
                    if displayOnly { return }
                    continue
                }
                let retry = base.count == 2 && position >= boundary && primaryScore.needsRetry(duration: audio.duration)
                if let secondary, !fromStart || !retry {
                    projection.finishDisplay(secondary, for: window, stop: stop)
                    handedOff = true
                }
                guard retry, !stop.stopped, !displayOnly || window == projection.selection else { break }
                let other = base[1 - required]
                let alternative: SpeechEvidence?
                if let secondary, fromStart {
                    alternative = await secondary.score(projection: projection, window: nil, stop: stop)
                } else {
                    alternative = await projection.replay(for: displayOnly ? window : nil, stop: stop) { [audio, preset] in
                        try await replay(audio, locale: other, preset: preset, format: format)
                    }
                }
                if let alternative, !stop.stopped, !displayOnly || window == projection.selection,
                   SpeechEvidence.winner([primaryScore, alternative]) == 1 {
                    language.adopted(other)
                }
                break
            }
        }
        await projection.drainDisplay(stop: stop)
    }

    private static func replay(_ audio: SpeechWindow, locale: Locale, preset: SpeechTranscriber.Preset,
                               format: AVAudioFormat) async throws -> SpeechEvidence {
        let module = SpeechTranscriber(locale: locale, preset: preset)
        let analyzer = SpeechAnalyzer(modules: [module])
        async let results: SpeechEvidence = {
            var evidence = SpeechEvidence()
            for try await result in module.results where result.isFinal {
                try Task.checkCancellation()
                evidence.add(result.text)
            }
            return evidence
        }()
        try Task.checkCancellation()
        try await analyzer.prepareToAnalyze(in: format)
        try Task.checkCancellation()
        guard let end = try await analyzer.analyzeSequence(audio.stream()) else {
            throw NativeError("字幕の再認識が完了しませんでした。")
        }
        try await analyzer.finalizeAndFinish(through: end)
        return try await results
    }
}
