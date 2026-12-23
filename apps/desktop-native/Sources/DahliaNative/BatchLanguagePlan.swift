import DahliaFoundation
import Foundation
import Speech

struct LanguageDetectionOptions: Decodable {
    let modelDirectory: String
    let candidates: [String]?
}

struct BatchLanguagePlan {
    let locales: [URL: Locale]
    let fallbackCount: Int

    static func load(_ clips: [RecordingClip], preferred: Locale, options: LanguageDetectionOptions?) async throws -> Self {
        guard let options else { return Self(locales: [:], fallbackCount: 0) }
        guard options.modelDirectory.hasPrefix("/") else { throw NativeError("言語モデルの保存先が不正です。") }
        let detector = WhisperKitBatchLanguageDetector(modelDownloadBaseURL: URL(filePath: options.modelDirectory))
        do {
            let plan = try await resolve(clips, preferred: preferred, candidates: options.candidates,
                                         supported: Array(await SpeechTranscriber.supportedLocales), detector: detector)
            await detector.unload()
            return plan
        } catch {
            await detector.unload()
            throw error
        }
    }

    static func resolve(_ clips: [RecordingClip], preferred: Locale, candidates: [String]?,
                        supported: [Locale], detector: any BatchLanguageDetecting) async throws -> Self {
        let eligible = SpeechLocaleCatalog.eligible(supported, candidates: candidates)
        let supportedCodes = Set(eligible.compactMap { WhisperLanguageIdentifier.supportedCanonicalIdentifier(from: $0.identifier) })
        let allowed = candidates.map { Set($0.compactMap(WhisperLanguageIdentifier.supportedCanonicalIdentifier)).intersection(supportedCodes) } ?? supportedCodes
        let preferences = [preferred.identifier] + (candidates ?? [])
        guard let fallback = preferences.compactMap(WhisperLanguageIdentifier.supportedCanonicalIdentifier)
            .first(where: allowed.contains) ?? allowed.min()
        else { throw NativeError("自動判定に使える言語がありません。認識言語を選び直してください。") }
        var locales: [URL: Locale] = [:]
        var fallbacks = 0
        for clip in clips {
            try Task.checkCancellation()
            let language: String
            do {
                let result = try await detector.detectLanguage(audioURL: clip.url, allowedLanguageIdentifiers: allowed)
                switch result {
                case let .detected(identifier, _):
                    guard let code = WhisperLanguageIdentifier.supportedCanonicalIdentifier(from: identifier), allowed.contains(code) else {
                        throw BatchLanguageDetectorError.inferenceFailed
                    }
                    language = code
                }
            } catch BatchLanguageDetectorError.modelPreparationFailed {
                throw NativeError("言語モデルを準備できません。接続を確認するか、言語を指定して再試行してください。")
            } catch BatchLanguageDetectorError.audioLoadingFailed {
                throw NativeError("言語判定用の音声を読み取れません。")
            } catch BatchLanguageDetectorError.inferenceFailed {
                fallbacks += 1
                language = fallback
            }
            guard let locale = TranscriptionLocaleResolver.locale(
                forDetectedLanguageIdentifier: language, recordedLocaleIdentifiers: preferences,
                supportedLocales: eligible
            ) else { throw NativeError("判定された言語は Apple Speech で使用できません。") }
            locales[clip.url] = locale
        }
        return Self(locales: locales, fallbackCount: fallbacks)
    }
}
