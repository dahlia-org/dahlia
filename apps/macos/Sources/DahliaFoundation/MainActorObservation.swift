import Observation

/// Registers synchronously, then coalesces replaceable projections after observed mutations commit.
@MainActor
package final class MainActorObservation<Value> {
    private let read: @MainActor () -> Value
    private let receive: @MainActor (Value) -> Void
    private var isCancelled = false

    package init(read: @escaping @MainActor () -> Value, receive: @escaping @MainActor (Value) -> Void) {
        self.read = read
        self.receive = receive
        track()
    }

    package func cancel() { isCancelled = true }

    private func track() {
        guard !isCancelled else { return }
        let value = withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.track() }
        }
        receive(value)
    }
}
