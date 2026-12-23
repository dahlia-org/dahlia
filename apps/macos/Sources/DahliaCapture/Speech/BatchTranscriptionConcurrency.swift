import DahliaFoundation
import Foundation
import Speech

package enum BatchTranscriptionConcurrency {
    package static let appleSpeechMaximum = 1
}

/// Keeps WhisperKit decoder access serialized while allowing the surrounding CAF pipeline to overlap work.
package struct SerializedBatchLanguageDetector: BatchLanguageDetecting {
    private let detector: any BatchLanguageDetecting
    private let limiter = BatchTranscriptionConcurrencyLimiter(limit: 1)

    package init(detector: any BatchLanguageDetecting) {
        self.detector = detector
    }

    package func detectLanguage(
        audioURL: URL,
        allowedLanguageIdentifiers: Set<String>? = nil
    ) async throws -> BatchLanguageDetectionOutcome {
        try await limiter.perform {
            try await detector.detectLanguage(
                audioURL: audioURL,
                allowedLanguageIdentifiers: allowedLanguageIdentifiers
            )
        }
    }

    package func unload() async {
        await limiter.performWithoutCancellation {
            await detector.unload()
        }
    }
}

/// Serializes Apple Speech analysis and retries one transient resource-exhaustion failure.
package struct AdaptiveBatchSpeechRecognizer: BatchSpeechRecognizing {
    private let recognizer: any BatchSpeechRecognizing
    private let limiter = BatchTranscriptionConcurrencyLimiter(limit: BatchTranscriptionConcurrency.appleSpeechMaximum)

    package init(recognizer: any BatchSpeechRecognizing) {
        self.recognizer = recognizer
    }

    package func recognize(audioURL: URL, locale: Locale) async throws -> [BatchSpeechRecognition] {
        do {
            return try await performRecognition(audioURL: audioURL, locale: locale)
        } catch where Self.isInsufficientResources(error) {
            await limiter.reduceLimit(to: 1)
            try Task.checkCancellation()
            return try await performRecognition(audioURL: audioURL, locale: locale)
        }
    }

    package func recognize(audioSlices: [BatchSpeechAudioSlice], locale: Locale) async throws -> [BatchSpeechRecognition] {
        try await recognize(audioSlices: audioSlices, locale: locale, onSliceConsumed: { _ in })
    }

    package func recognize(
        audioSlices: [BatchSpeechAudioSlice],
        locale: Locale,
        onSliceConsumed: @escaping @Sendable (Int) async -> Void
    ) async throws -> [BatchSpeechRecognition] {
        do {
            return try await performRecognition(
                audioSlices: audioSlices,
                locale: locale,
                onSliceConsumed: onSliceConsumed
            )
        } catch where Self.isInsufficientResources(error) {
            await limiter.reduceLimit(to: 1)
            try Task.checkCancellation()
            return try await performRecognition(
                audioSlices: audioSlices,
                locale: locale,
                onSliceConsumed: onSliceConsumed
            )
        }
    }

    package func currentConcurrencyLimit() async -> Int {
        await limiter.currentLimit()
    }

    package func unload() async {
        await limiter.performWithoutCancellation {
            await recognizer.unload()
        }
        await limiter.resetLimit(to: BatchTranscriptionConcurrency.appleSpeechMaximum)
    }

    private func performRecognition(audioURL: URL, locale: Locale) async throws -> [BatchSpeechRecognition] {
        try await limiter.perform {
            try await recognizer.recognize(audioURL: audioURL, locale: locale)
        }
    }

    private func performRecognition(
        audioSlices: [BatchSpeechAudioSlice],
        locale: Locale,
        onSliceConsumed: @escaping @Sendable (Int) async -> Void
    ) async throws -> [BatchSpeechRecognition] {
        try await limiter.perform {
            try await recognizer.recognize(
                audioSlices: audioSlices,
                locale: locale,
                onSliceConsumed: onSliceConsumed
            )
        }
    }

    private static func isInsufficientResources(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == SFSpeechErrorDomain
            && error.code == SFSpeechError.Code.insufficientResources.rawValue
    }
}
