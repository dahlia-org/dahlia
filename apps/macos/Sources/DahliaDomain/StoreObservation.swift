import DahliaStorage
import Foundation
import GRDB

/// A read projection subscription whose database and query stay inside the owning feature.
@MainActor
package struct StoreObservation<Value> {
    private let subscribe: (@escaping @MainActor (any Error) -> Void, @escaping @MainActor (Value) -> Void) -> StoreObservationToken

    package init<Reducer: ValueReducer>(database: any ReadDatabase, observation: ValueObservation<Reducer>) where Reducer.Value == Value {
        subscribe = { onError, onChange in
            StoreObservationToken(observation.start(in: database.reader, onError: onError, onChange: onChange))
        }
    }

    package func start(
        onError: @escaping @MainActor (any Error) -> Void,
        onChange: @escaping @MainActor (Value) -> Void
    ) -> StoreObservationToken {
        subscribe(onError, onChange)
    }
}

@MainActor
package final class StoreObservationToken {
    private let subscription: AnyDatabaseCancellable

    init(_ subscription: AnyDatabaseCancellable) { self.subscription = subscription }

    package func cancel() { subscription.cancel() }
}
