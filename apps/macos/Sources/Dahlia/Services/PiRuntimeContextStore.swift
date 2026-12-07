import Foundation
import Synchronization

/// Whether the app's account has written Pi's configuration, so AI work can start.
final class PiRuntimeContextStore: Sendable {
    static let didChange = Notification.Name("DahliaPiRuntimeContextDidChange")
    static let shared = PiRuntimeContextStore()

    private struct State: Sendable {
        var generation = 0
        var isConfigured = false
        var isActivating = false
        var credentialCleanupID: UUID?
        var providers: [String: ProviderAccount] = [:]
    }

    struct Configuration: Sendable {
        let generation: Int
        let isConfigured: Bool
        let providers: [String: ProviderAccount]
    }

    private let state = Mutex(State())

    var isConfigured: Bool {
        state.withLock(\.isConfigured)
    }

    var configuration: Configuration {
        state.withLock {
            Configuration(
                generation: $0.generation,
                isConfigured: $0.isConfigured,
                providers: $0.providers
            )
        }
    }

    func beginActivation() {
        state.withLock {
            $0.generation += 1
            $0.isConfigured = false
            $0.isActivating = true
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func activationFailed() {
        state.withLock {
            $0.isConfigured = false
            $0.isActivating = false
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func apply(providers: [ProviderAccount] = []) {
        let bindings = Dictionary(providers.map { ($0.piProviderID, $0) }, uniquingKeysWith: { first, _ in first })
        state.withLock {
            $0.generation += 1
            $0.providers = bindings
            $0.isConfigured = true
            $0.isActivating = false
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func beginCredentialCleanup() -> UUID {
        let id = UUID()
        state.withLock {
            $0.generation += 1
            $0.credentialCleanupID = id
        }
        return id
    }

    func endCredentialCleanup(_ id: UUID) {
        let ended = state.withLock {
            guard $0.credentialCleanupID == id else { return false }
            $0.credentialCleanupID = nil
            return true
        }
        if ended { NotificationCenter.default.post(name: Self.didChange, object: nil) }
    }

    /// Cleanup's own connection may start after configuration is written; consumers wait until cleanup finishes too.
    func waitUntilActive(duringCredentialCleanup: Bool = false) async throws {
        let changes = NotificationCenter.default.notifications(named: Self.didChange)
        try Task.checkCancellation()
        if try isActive(duringCredentialCleanup: duringCredentialCleanup) { return }
        for await _ in changes {
            try Task.checkCancellation()
            if try isActive(duringCredentialCleanup: duringCredentialCleanup) { return }
        }
        throw CancellationError()
    }

    private func isActive(duringCredentialCleanup: Bool) throws -> Bool {
        let current = state.withLock { $0 }
        guard !current.isActivating else { return false }
        guard duringCredentialCleanup || current.credentialCleanupID == nil else { return false }
        guard current.isConfigured else { throw AIConfigurationError.accountNotReady }
        return true
    }
}
