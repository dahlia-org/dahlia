import Foundation
import Synchronization

/// An owner's low-frequency domain events. Registration is synchronous; sign-out callbacks run before send returns.
@MainActor
package final class MainActorEventSource<Value: Sendable> {
    private var callbacks: [UUID: @MainActor @Sendable (Value) -> Void] = [:]
    private nonisolated let streams = Mutex<[UUID: AsyncStream<Value>.Continuation]>([:])

    package nonisolated init() {}

    package func send(_ value: Value) {
        // A callback can release its own observation or register another one.
        for callback in Array(callbacks.values) {
            callback(value)
        }
        streams.withLock { subscribers in
            for subscriber in subscribers.values {
                subscriber.yield(value)
            }
        }
    }

    package func observe(_ receive: @escaping @MainActor @Sendable (Value) -> Void) -> MainActorEventObservation {
        let id = UUID()
        callbacks[id] = receive
        return MainActorEventObservation { [weak self] in self?.callbacks[id] = nil }
    }

    /// Account transitions must retain their order, including disconnect followed immediately by reconnect.
    package nonisolated func events() -> AsyncStream<Value> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self)
        continuation.onTermination = { [weak self] _ in self?.streams.withLock { $0[id] = nil } }
        streams.withLock { $0[id] = continuation }
        return stream
    }

    deinit {
        let subscribers = streams.withLock { Array($0.values) }
        for subscriber in subscribers {
            subscriber.finish()
        }
    }
}

@MainActor
package final class MainActorEventObservation {
    private let cancel: @MainActor @Sendable () -> Void
    init(cancel: @escaping @MainActor @Sendable () -> Void) { self.cancel = cancel }
    isolated deinit { cancel() }
}
