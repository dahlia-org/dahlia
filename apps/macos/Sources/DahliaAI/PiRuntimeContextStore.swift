import DahliaDomain
import DahliaFoundation
import Foundation
import Synchronization

/// Whether the app's account has written Pi's configuration, so AI work can start.
package final class PiRuntimeContextStore: Sendable {
    package static let didChange = PiRuntimeContextChanged.name

    private struct State: Sendable {
        var generation = 0
        var isConfigured = false
        var isActivating = false
        var providers: [String: ProviderAccount] = [:]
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
        let changed = state.withLock {
            guard !$0.isConfigured, !$0.isActivating else { return false }
            $0.isActivating = true
            return true
        }
        if changed { NotificationCenter.default.post(PiRuntimeContextChanged()) }
    }

    package func beginActivation() {
        state.withLock {
            $0.generation += 1
            $0.isConfigured = false
            $0.isActivating = true
        }
        NotificationCenter.default.post(PiRuntimeContextChanged())
    }

    package func activationFailed() {
        state.withLock {
            $0.isConfigured = false
            $0.isActivating = false
        }
        NotificationCenter.default.post(PiRuntimeContextChanged())
    }

    package func apply(providers: [ProviderAccount] = [], directory: ProviderAccountDirectory = ProviderAccountDirectory()) {
        let bindings = Dictionary(providers.map { (directory.piProviderID(for: $0), $0) }, uniquingKeysWith: { first, _ in first })
        state.withLock {
            $0.generation += 1
            $0.providers = bindings
            $0.isConfigured = true
            $0.isActivating = false
        }
        NotificationCenter.default.post(PiRuntimeContextChanged())
    }

    /// Waits while the configuration is being written; throws when it is not ready.
    package func waitUntilActive() async throws {
        let changes = NotificationCenter.default.messages(for: PiRuntimeContextChanged.self)
        try Task.checkCancellation()
        if try isActive() { return }
        for await _ in changes {
            try Task.checkCancellation()
            if try isActive() { return }
        }
        throw CancellationError()
    }

    private func isActive() throws -> Bool {
        let current = state.withLock { $0 }
        guard !current.isActivating else { return false }
        guard current.isConfigured else { throw AIConfigurationError.accountNotReady }
        return true
    }
}

package struct PiRuntimeContextChanged: EmptyNotificationMessage {
    package typealias Subject = NSObject
    package static let name = Notification.Name("DahliaPiRuntimeContextDidChange")
    package init() {}
}
