import Foundation

@MainActor
package final class MainActorEventTask {
    private let task: Task<Void, Never>

    package init<Value: Sendable>(source: MainActorEventSource<Value>, handler: @escaping @MainActor @Sendable (Value) async -> Void) {
        let events = source.events()
        task = Task {
            for await event in events {
                guard !Task.isCancelled else { return }
                await handler(event)
            }
        }
    }

    isolated deinit { task.cancel() }
}
