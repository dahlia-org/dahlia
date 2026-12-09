import DahliaDomain
import DahliaFoundation
import Foundation
import Synchronization

/// Whether the app's account has written Pi's configuration, so AI work can start.
package final class PiRuntimeContextStore: Sendable {
    private struct State: Sendable {
        var generation = 0
        var isConfigured = false
        var isActivating = false
        var providers: [String: ProviderAccount] = [:]
        var subscribers: [UUID: AsyncStream<Void>.Continuation] = [:]
    }

    package struct Configuration: Sendable {
        package let generation: Int
        package let isConfigured: Bool
        package let providers: [String: ProviderAccount]
    }

    package let recordingActivity = RecordingActivitySource()

    package init() {}

    private let state = Mutex(State())

    package var isConfigured: Bool {
        state.withLock(\.isConfigured)
    }

    package var configuration: Configuration {
        state.withLock {
            Configuration(
                generation: $0.generation,
                isConfigured: $0.isConfigured,
                providers: $0.providers
            )
        }
    }

    /// Marks the first queued activation before its task can suspend or a model listing can race it.
    package func prepareActivationIfNeeded() {
        update {
            guard !$0.isConfigured, !$0.isActivating else { return false }
            $0.isActivating = true
            return true
        }
    }

    package func beginActivation() {
        update {
            $0.generation += 1
            $0.isConfigured = false
            $0.isActivating = true
            return true
        }
    }

    package func activationFailed() {
        update {
            $0.isConfigured = false
            $0.isActivating = false
            return true
        }
    }

    package func apply(providers: [ProviderAccount] = [], directory: ProviderAccountDirectory = ProviderAccountDirectory()) {
        let bindings = Dictionary(providers.map { (directory.piProviderID(for: $0), $0) }, uniquingKeysWith: { first, _ in first })
        update {
            $0.generation += 1
            $0.providers = bindings
            $0.isConfigured = true
            $0.isActivating = false
            return true
        }
    }

    /// Waits while the configuration is being written; throws when it is not ready.
    package func waitUntilActive() async throws {
        let id = UUID()
        let changes = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        changes.continuation.onTermination = { [weak self] _ in
            self?.state.withLock { $0.subscribers[id] = nil }
        }
        // Register before checking state, so a concurrent activation cannot be missed.
        state.withLock { $0.subscribers[id] = changes.continuation }
        defer { changes.continuation.finish() }
        try Task.checkCancellation()
        if try isActive() { return }
        for await _ in changes.stream {
            try Task.checkCancellation()
            if try isActive() { return }
        }
        throw CancellationError()
    }

    private func update(_ change: (inout State) -> Bool) {
        state.withLock { state in
            guard change(&state) else { return }
            for subscriber in state.subscribers.values {
                subscriber.yield(())
            }
        }
    }

    deinit {
        let subscribers = state.withLock { Array($0.subscribers.values) }
        for subscriber in subscribers {
            subscriber.finish()
        }
    }

    private func isActive() throws -> Bool {
        let current = state.withLock { $0 }
        guard !current.isActivating else { return false }
        guard current.isConfigured else { throw AIConfigurationError.accountNotReady }
        return true
    }
}
