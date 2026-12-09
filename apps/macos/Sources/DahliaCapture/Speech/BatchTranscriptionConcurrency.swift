import DahliaFoundation
import Foundation
import Speech

package enum BatchTranscriptionConcurrency {
    package static let appleSpeechMaximum = 1
}

package actor BatchTranscriptionConcurrencyLimiter {
    private struct Waiter {
        package let id: UUID
        package let continuation: CheckedContinuation<Void, Error>

        package init(id: UUID, continuation: CheckedContinuation<Void, Error>) {
            self.id = id
            self.continuation = continuation
        }
    }

    private var limit: Int
    private var activeCount = 0
    private var waiters: [Waiter] = []

    package init(limit: Int) {
        self.limit = max(1, limit)
    }

    package func perform<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    package func performWithoutCancellation<T: Sendable>(
        _ operation: @escaping @Sendable () async -> T
    ) async -> T {
        await acquireWithoutCancellation()
        defer { release() }
        return await operation()
    }

    package func reduceLimit(to newLimit: Int) {
        limit = min(limit, max(1, newLimit))
        resumeWaitersIfPossible()
    }

    package func resetLimit(to newLimit: Int) {
        limit = max(1, newLimit)
        resumeWaitersIfPossible()
    }

    package func currentLimit() -> Int {
        limit
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if activeCount < limit {
            activeCount += 1
            return
        }
        let id = UUID.v7()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append(Waiter(id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
    }

    private func acquireWithoutCancellation() async {
        if activeCount < limit {
            activeCount += 1
            return
        }
        let id = UUID.v7()
        // This path is reserved for cleanup. It must reach the underlying unload even when
        // the queue processor itself was cancelled.
        _ = try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            waiters.append(Waiter(id: id, continuation: continuation))
        }
    }

    private func release() {
        activeCount = max(0, activeCount - 1)
        resumeWaitersIfPossible()
    }

    private func resumeWaitersIfPossible() {
        while activeCount < limit, !waiters.isEmpty {
            activeCount += 1
            waiters.removeFirst().continuation.resume()
        }
    }

    private func cancelWaiter(id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }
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
