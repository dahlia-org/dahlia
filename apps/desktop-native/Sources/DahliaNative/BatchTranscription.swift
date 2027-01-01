@preconcurrency import AVFoundation
import Speech

struct SpeechStalled: LocalizedError {
    let minutes: Int
    var errorDescription: String? { "音声解析が\(minutes)分間進まなかったため、文字起こしを停止しました。" }
}

struct SpeechSpan: Sendable {
    let startMs: Int
    let endMs: Int
    let text: String

    init(_ text: String, range: CMTimeRange, offset: Double) throws {
        guard let start = Int(exactly: ((offset + range.start.seconds) * 1000).rounded()),
              let end = Int(exactly: ((offset + range.end.seconds) * 1000).rounded()), start >= 0, end >= start else {
            throw NativeError("発話時刻を取得できません。")
        }
        startMs = start
        endMs = end
        self.text = text
    }
}

struct BatchCandidate: Sendable {
    var lines: [SpeechSpan] = []
    var evidence = SpeechEvidence()

    static func select(_ candidates: [Self]) -> (output: Int, next: Int, fallbackCount: Int) {
        let winner = SpeechEvidence.winner(candidates.map(\.evidence))
        let index = candidates[winner].lines.isEmpty ? candidates.firstIndex { !$0.lines.isEmpty } ?? winner : winner
        let missing = !candidates[index].evidence.hasConfidence && candidates.indices.contains {
            $0 != index && !candidates[$0].lines.isEmpty && !candidates[$0].evidence.hasConfidence
        }
        return (index, winner, missing ? 1 : 0)
    }
}

struct BatchTranscript: Encodable {
    let lines: [TranscriptLine]
    let fallbackCount: Int
}

struct BatchRun {
    let lines: [TranscriptLine]
    let fallbackCount: Int
    let attempts: Int
}

struct BatchTranscription {
    let locale: Locale
    let stallMinutes: Int

    init(locale: Locale, stallMinutes: Int) throws {
        guard (1...3).contains(stallMinutes) else { throw NativeError("音声解析の待機時間を確認してください。") }
        self.locale = locale
        self.stallMinutes = stallMinutes
    }

    func transcribe(detection: LanguageDetectionOptions?) async throws -> BatchTranscript {
        let clips = try recordingClips()
        let locales: [Locale]
        if let detection {
            locales = try await SpeechLocaleCatalog.load().recognitionLocales(preferred: locale, candidates: detection.candidates)
        } else {
            locales = [locale]
            let module = SpeechTranscriber(locale: locale, preset: .transcription)
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                try await request.downloadAndInstall()
            }
        }
        let runs = try await transcribe(clips, locales: locales)
        return BatchTranscript(lines: runs.flatMap(\.lines), fallbackCount: runs.reduce(0) { $0 + $1.fallbackCount })
    }

    func transcribe(_ clips: [RecordingClip], locales: [Locale]) async throws -> [BatchRun] {
        guard !locales.isEmpty else { throw NativeError("認識言語を選択してください。") }
        let reference = clips.filter { $0.source == "system" }
        var results: [BatchRun] = []
        var previous = [String: Int]()
        for run in try RecordingClip.continuousRuns(clips) {
            let first = run[0]
            func line(_ span: SpeechSpan) -> TranscriptLine {
                TranscriptLine(startMs: span.startMs, endMs: span.endMs, source: first.source, text: span.text)
            }
            let offset = first.start - clips[0].start
            let echo = first.usesEchoCancellation ? reference : []
            if locales.count == 1 {
                let spans = try await recognize(run, offset: offset, reference: echo, locale: locales[0])
                results.append(BatchRun(lines: spans.map(line), fallbackCount: 0, attempts: 1))
                continue
            }
            var preset = SpeechTranscriber.Preset.transcription
            preset.attributeOptions = [.transcriptionConfidence, .audioTimeRange]
            let modules = locales.map { SpeechTranscriber(locale: $0, preset: preset) }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
                throw NativeError("文字起こし用の音声形式を取得できません。")
            }
            let input = BatchAudioInput(clips: run, reference: echo, format: format)
            var current = previous[first.source] ?? 0
            while let window = try await input.nextWindow() {
                let start = offset + window.start
                var candidates: [BatchCandidate] = []
                let order = [current] + locales.indices.filter { $0 != current }
                for index in order {
                    try Task.checkCancellation()
                    let module = SpeechTranscriber(locale: locales[index], preset: preset)
                    let candidate = try await analyze(module, format: format, offset: start, automatic: true) { analyzer, _ in
                        try await analyzer.analyzeSequence(window.stream())
                    }
                    candidates.append(candidate)
                    if !candidate.evidence.needsRetry(duration: window.duration) { break }
                }
                let selected = BatchCandidate.select(candidates)
                current = order[selected.next]
                results.append(BatchRun(lines: candidates[selected.output].lines.map(line),
                                        fallbackCount: selected.fallbackCount, attempts: candidates.count))
            }
            previous[first.source] = current
        }
        return results
    }

    func recognize(
        _ clips: [RecordingClip], offset: Double, reference: [RecordingClip], locale: Locale,
        clock: any BatchSpeechWatchdogClock = ContinuousBatchSpeechWatchdogClock()
    ) async throws -> [SpeechSpan] {
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw NativeError("文字起こし用の音声形式を取得できません。")
        }
        let input = BatchAudioInput(clips: clips, reference: reference, format: format)
        return try await analyze(module, format: format, offset: offset, automatic: false, clock: clock) { analyzer, watchdog in
            let stream = AsyncThrowingStream<AnalyzerInput, Error>(unfolding: {
                let buffer = try await input.next()
                if buffer != nil { await watchdog.recordProgress() }
                return buffer
            })
            let end = try await analyzer.analyzeSequence(stream)
            return await input.finished ? end : nil
        }.lines
    }

    private func analyze(
        _ module: SpeechTranscriber, format: AVAudioFormat, offset: Double, automatic: Bool,
        clock: any BatchSpeechWatchdogClock = ContinuousBatchSpeechWatchdogClock(),
        feed: (SpeechAnalyzer, BatchSpeechAnalysisWatchdog) async throws -> CMTime?
    ) async throws -> BatchCandidate {
        let analyzer = SpeechAnalyzer(modules: [module])
        let watchdog = BatchSpeechAnalysisWatchdog(timeout: .seconds(stallMinutes * 60), clock: clock) {
            await analyzer.cancelAndFinishNow()
        }
        await watchdog.start()
        let results = Task { try await collect(module, watchdog: watchdog, offset: offset, automatic: automatic) }
        do {
            try await analyzer.prepareToAnalyze(in: format)
            await watchdog.recordProgress()
            guard let end = try await feed(analyzer, watchdog) else {
                throw NativeError("音声解析が最後まで完了しませんでした。")
            }
            try await analyzer.finalizeAndFinish(through: end)
            let spans = try await results.value
            await watchdog.stop()
            if await watchdog.didTimeOut { throw SpeechStalled(minutes: stallMinutes) }
            return spans
        } catch {
            await watchdog.stop()
            results.cancel()
            await analyzer.cancelAndFinishNow()
            _ = try? await results.value
            if await watchdog.didTimeOut { throw SpeechStalled(minutes: stallMinutes) }
            throw error
        }
    }

    private func collect(_ module: SpeechTranscriber, watchdog: BatchSpeechAnalysisWatchdog,
                         offset: Double, automatic: Bool) async throws -> BatchCandidate {
        var candidate = BatchCandidate()
        for try await result in module.results {
            await watchdog.recordProgress()
            guard result.isFinal else { continue }
            let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if automatic {
                guard text.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                candidate.evidence.add(result.text)
            }
            candidate.lines.append(try SpeechSpan(text, range: result.range, offset: offset))
        }
        return candidate
    }
}
