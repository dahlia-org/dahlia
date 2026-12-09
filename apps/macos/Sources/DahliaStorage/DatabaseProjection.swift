import Foundation
import GRDB

/// Only rebuildable projections use latest-value buffering; durable writes never enter this stream.
package func databaseProjection<Value: Sendable>(
    in database: any ReadDatabase,
    fetch: @escaping @Sendable (Database) throws -> Value
) -> AsyncThrowingStream<Value, any Error> {
    databaseProjection(in: database, observation: ValueObservation.tracking(fetch))
}

package func databaseProjection<Reducer: ValueReducer>(
    in database: any ReadDatabase,
    observation: ValueObservation<Reducer>
) -> AsyncThrowingStream<Reducer.Value, any Error> where Reducer.Value: Sendable {
    AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
        let task = Task {
            do {
                for try await value in observation.values(in: database.reader, bufferingPolicy: .bufferingNewest(1)) {
                    try Task.checkCancellation()
                    continuation.yield(value)
                }
                continuation.finish()
            } catch { continuation.finish(throwing: error) }
        }
        continuation.onTermination = { _ in task.cancel() }
    }
}

/// Registration observes only a signal; input-sized queries always use the asynchronous reader.
package func databaseProjection<Value: Sendable>(
    in database: any ReadDatabase,
    invalidation: ValueObservation<ValueReducers.Fetch<Void>>,
    fetch: @escaping @Sendable (Database) throws -> Value
) -> AsyncThrowingStream<Value, any Error> {
    AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
        let task = Task {
            do {
                for try await _ in invalidation.values(in: database.reader, bufferingPolicy: .bufferingNewest(1)) {
                    let value = try await database.read(fetch)
                    try Task.checkCancellation()
                    continuation.yield(value)
                }
                continuation.finish()
            } catch { continuation.finish(throwing: error) }
        }
        continuation.onTermination = { _ in task.cancel() }
    }
}
