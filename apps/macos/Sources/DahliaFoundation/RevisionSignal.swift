import Foundation
import Synchronization

/// An owner's invalidation revision. Consumers rebuild from that owner's current state.
package final class RevisionSignal: Sendable {
    private struct State {
        var revision = 0
        var subscribers: [UUID: AsyncStream<Int>.Continuation] = [:]
    }

    private let state = Mutex(State())
    package init() {}
    package var current: Int { state.withLock { $0.revision } }

    package func advance() {
        state.withLock { state in
            state.revision += 1
            for subscriber in state.subscribers.values {
                subscriber.yield(state.revision)
            }
        }
    }

    package func updates() -> AsyncStream<Int> {
        let id = UUID()
        let pair = AsyncStream.makeStream(of: Int.self, bufferingPolicy: .bufferingNewest(1))
        pair.continuation.onTermination = { [weak self] _ in
            self?.state.withLock { $0.subscribers[id] = nil }
        }
        state.withLock { state in
            state.subscribers[id] = pair.continuation
            pair.continuation.yield(state.revision)
        }
        return pair.stream
    }

    deinit {
        let subscribers = state.withLock { Array($0.subscribers.values) }
        for subscriber in subscribers {
            subscriber.finish()
        }
    }
}
