@preconcurrency import AVFoundation
import Speech

struct SpeechStalled: LocalizedError {
    let minutes: Int
    var errorDescription: String? { "音声解析が\(minutes)分間進まなかったため、文字起こしを停止しました。" }
}

struct BatchResult: Encodable {
    let lines: [TranscriptLine]
    let fallbackCount: Int
}

struct BatchTranscription {
    let locale: Locale
    let stallMinutes: Int

    init(locale: Locale, stallMinutes: Int) throws {
        guard (1...3).contains(stallMinutes) else { throw NativeError("音声解析の待機時間を確認してください。") }
        self.locale = locale
        self.stallMinutes = stallMinutes
    }

    func transcribe(detection: LanguageDetectionOptions?) async throws -> BatchResult {
        let clips = try recordingClips()
        let plan = try await BatchLanguagePlan.load(clips, preferred: locale, options: detection)
        let reference = clips.filter { $0.source == "system" }
        var lines: [TranscriptLine] = []
        for run in try RecordingClip.continuousRuns(clips, locales: plan.locales) {
            try Task.checkCancellation()
            let offset = run[0].start - clips[0].start
            lines += try await recognize(run, offset: offset, reference: run[0].usesEchoCancellation ? reference : [],
                                         detectedLocale: plan.locales[run[0].url])
        }
        guard !lines.isEmpty else { throw NativeError("認識できる発話がありませんでした。") }
        return BatchResult(lines: lines.sorted { $0.startMs < $1.startMs }, fallbackCount: plan.fallbackCount)
    }

    func recognize(
        _ clips: [RecordingClip], offset: Double, reference: [RecordingClip], detectedLocale: Locale? = nil,
        clock: any BatchSpeechWatchdogClock = ContinuousBatchSpeechWatchdogClock()
    ) async throws -> [TranscriptLine] {
        guard let first = clips.first else { throw NativeError("録音ファイルがありません。") }
        let module = SpeechTranscriber(locale: detectedLocale ?? locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw NativeError("文字起こし用の音声形式を取得できません。")
        }
        let input = BatchAudioInput(clips: clips, reference: reference, format: format)
        let analyzer = SpeechAnalyzer(modules: [module])
        let watchdog = BatchSpeechAnalysisWatchdog(timeout: .seconds(stallMinutes * 60), clock: clock) {
            await analyzer.cancelAndFinishNow()
        }
        let stream = AsyncThrowingStream<AnalyzerInput, Error>(unfolding: {
            let buffer = try await input.next()
            if buffer != nil { await watchdog.recordProgress() }
            return buffer
        })
        await watchdog.start()
        let results = Task { try await collect(module, watchdog: watchdog, source: first.source, offset: offset) }
        do {
            try await analyzer.prepareToAnalyze(in: format)
            await watchdog.recordProgress()
            guard let end = try await analyzer.analyzeSequence(stream), await input.finished else {
                throw NativeError("音声解析が最後まで完了しませんでした。")
            }
            try await analyzer.finalizeAndFinish(through: end)
            let lines = try await results.value
            await watchdog.stop()
            if await watchdog.didTimeOut { throw SpeechStalled(minutes: stallMinutes) }
            return lines
        } catch {
            await watchdog.stop()
            results.cancel()
            if await watchdog.didTimeOut { throw SpeechStalled(minutes: stallMinutes) }
            await analyzer.cancelAndFinishNow()
            _ = try? await results.value
            throw error
        }
    }

    private func collect(_ module: SpeechTranscriber, watchdog: BatchSpeechAnalysisWatchdog,
                         source: String, offset: Double) async throws -> [TranscriptLine] {
        var lines: [TranscriptLine] = []
        for try await result in module.results {
            await watchdog.recordProgress()
            guard result.isFinal else { continue }
            let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let start = (offset + result.range.start.seconds) * 1000
            let end = (offset + result.range.end.seconds) * 1000
            guard let startMs = Int(exactly: start.rounded()), let endMs = Int(exactly: end.rounded()) else {
                throw NativeError("発話時刻を取得できません。")
            }
            lines.append(TranscriptLine(startMs: startMs, endMs: endMs, source: source, text: text))
        }
        return lines
    }
}
