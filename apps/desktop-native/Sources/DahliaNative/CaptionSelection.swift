import AVFoundation
import Speech
import Synchronization

struct SpeechWindow: Sendable {
    static let seconds = 20.0
    let sampleRate: Double
    private var packets: [AnalyzerInput] = []
    private var firstFrame = 0
    private var lastFrame = 0
    private var lastPacket = 0

    init(sampleRate: Double) { self.sampleRate = sampleRate }

    var isEmpty: Bool { packets.isEmpty }
    var start: Double { Double(firstFrame) / sampleRate }
    var duration: Double { Double(lastFrame - firstFrame) / sampleRate }
    var audio: ArraySlice<AnalyzerInput> { packets.prefix(lastPacket) }

    mutating func append(_ sample: AnalyzerInput, at position: Int, silent: Bool) {
        if packets.isEmpty {
            guard !silent else { return }
            firstFrame = position
        }
        packets.append(sample)
        if !silent {
            lastFrame = position + Int(sample.buffer.frameLength)
            lastPacket = packets.count
        }
    }

    func stream() -> AsyncStream<AnalyzerInput> {
        AsyncStream { stream in
            for sample in audio { stream.yield(sample) }
            stream.finish()
        }
    }
}

struct CaptionDetection: Decodable, Sendable {
    let preferred: String
    let candidates: [String]?

    func locales() async throws -> [Locale] {
        try await locales(in: SpeechLocaleCatalog.load())
    }

    func locales(in catalog: SpeechLocaleCatalog) throws -> [Locale] {
        Array(try catalog.recognitionLocales(preferred: Locale(identifier: preferred), candidates: candidates).prefix(2))
    }
}

struct SpeechEvidence: Sendable {
    private static let minimumSeconds = 1.5
    private var seconds = 0.0
    private var weighted = 0.0
    private var score: Double { weighted / max(Self.minimumSeconds, seconds) }

    mutating func add(duration: Double, confidence: Double?) {
        guard let confidence, duration.isFinite, duration > 0 else { return }
        let weight = min(duration, 1)
        seconds += weight
        weighted += weight * confidence
    }

    mutating func add(_ text: AttributedString) {
        var end = 0.0
        for run in text.runs {
            guard let range = run.audioTimeRange, let confidence = run.transcriptionConfidence,
                  text[run.range].characters.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            add(duration: range.end.seconds - max(end, range.start.seconds), confidence: confidence)
            end = max(end, range.end.seconds)
        }
    }

    mutating func merge(_ other: Self) {
        seconds += other.seconds
        weighted += other.weighted
    }

    func needsRetry(duration: Double) -> Bool {
        // A few confident words can hide a missed language change in the rest of the audio.
        seconds == 0 || (duration >= Self.minimumSeconds && (score < 0.82 || seconds < duration * 0.4))
    }

    var hasLanguageEvidence: Bool { seconds >= Self.minimumSeconds }

    var hasConfidence: Bool { seconds > 0 }

    private func rank(longest: Double) -> Double {
        weighted / max(Self.minimumSeconds, seconds, longest / 2)
    }

    static func winner(_ evidence: [Self]) -> Int {
        let current = 0
        let eligible = evidence.indices.filter { evidence[$0].hasLanguageEvidence && evidence[$0].score >= 0.55 }
        let longest = eligible.map { evidence[$0].seconds }.max() ?? 0
        func rank(_ index: Int) -> Double { evidence[index].rank(longest: longest) }
        guard let best = eligible.max(by: { rank($0) < rank($1) }) else { return current }
        return !evidence[current].hasLanguageEvidence || rank(best) > rank(current) + 0.10 ? best : current
    }
}

// Late decisions flow forward to reconnected inputs until they have their own decision.
final class CaptionLanguage: Sendable {
    private struct Decision {
        var range: Int
        var locale: Locale?
    }
    private final class History: Sendable {
        let active = Mutex([0: Decision(range: 0)])
    }
    private let history: History
    private let range: Int

    init() { history = History(); range = 0 }
    private init(history: History, range: Int) { self.history = history; self.range = range }

    deinit { history.active.withLock { $0[range] = nil } }

    func successor() -> CaptionLanguage {
        history.active.withLock { $0[range + 1] = $0[range] }
        return CaptionLanguage(history: history, range: range + 1)
    }

    func initial(in locales: [Locale], fallback: Int) -> Int {
        history.active.withLock { $0[range]?.locale.flatMap { locales.firstIndex(of: $0) } ?? fallback }
    }

    func adopted(_ locale: Locale) {
        history.active.withLock { active in
            guard !Task.isCancelled else { return }
            for (input, decision) in active where input >= range && decision.range <= range {
                active[input] = Decision(range: range, locale: locale)
            }
        }
    }
}

struct AutomaticDisplay: Sendable, Equatable {
    let alternative: Locale?
    let initial: Int

    init?(draft: String, candidates: [Locale]) {
        guard let fixed = candidates.firstIndex(where: { $0.identifier(.bcp47) == draft }) else { return nil }
        alternative = candidates.first { $0 != candidates[fixed] }
        initial = fixed
    }
}
