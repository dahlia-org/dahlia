import Foundation
import Synchronization

package enum RecordingActivity: Sendable {
    case idle, active

    package var isActive: Bool { self == .active }
}

package protocol RecordingActivityObserving: Sendable {
    var current: RecordingActivity { get }
    func updates() -> AsyncStream<RecordingActivity>
}

/// An injected, replaying signal. The current value also guards synchronous commit boundaries.
package final class RecordingActivitySource: RecordingActivityObserving, Sendable {
    private struct State {
        var manualActivity = RecordingActivity.idle
        var owners: Set<UUID> = []
        var current: RecordingActivity { manualActivity.isActive || !owners.isEmpty ? .active : .idle }
        var subscribers: [UUID: AsyncStream<RecordingActivity>.Continuation] = [:]
    }

    private let state = Mutex(State())

    package init() {}

    package var current: RecordingActivity { state.withLock { $0.current } }

    package func update(_ activity: RecordingActivity) {
        change { $0.manualActivity = activity }
    }

    /// Preparation, capture and UI finalization may overlap without making each other appear idle.
    package func beginActivity() -> RecordingActivityLease {
        let id = UUID()
        change { $0.owners.insert(id) }
        return RecordingActivityLease { [self] in change { $0.owners.remove(id) } }
    }

    private func change(_ update: (inout State) -> Void) {
        state.withLock { state in
            let previous = state.current
            update(&state)
            guard state.current != previous else { return }
            for continuation in state.subscribers.values {
                continuation.yield(state.current)
            }
        }
    }

    package func updates() -> AsyncStream<RecordingActivity> {
        let id = UUID()
        let pair = AsyncStream.makeStream(of: RecordingActivity.self, bufferingPolicy: .bufferingNewest(1))
        pair.continuation.onTermination = { [weak self] _ in
            self?.state.withLock { $0.subscribers[id] = nil }
        }
        state.withLock { state in
            state.subscribers[id] = pair.continuation
            pair.continuation.yield(state.current)
        }
        return pair.stream
    }

    deinit {
        let subscribers = state.withLock { $0.subscribers }
        for continuation in subscribers.values {
            continuation.finish()
        }
    }
}

package final class RecordingActivityLease: Sendable {
    private let release: @Sendable () -> Void
    fileprivate init(release: @escaping @Sendable () -> Void) { self.release = release }
    deinit { release() }
}
