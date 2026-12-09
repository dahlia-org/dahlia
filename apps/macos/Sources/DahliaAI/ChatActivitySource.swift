import os

/// A synchronous admission snapshot: background work never needs the interactive actor to check it.
package final class ChatActivitySource: Sendable {
    package struct Snapshot: Sendable {
        package var generation = 0
        package var isBusy = false
    }

    private let state = OSAllocatedUnfairLock(initialState: Snapshot())

    package init() {}

    package var current: Snapshot { state.withLock { $0 } }

    package func beginTurn() {
        state.withLock {
            $0.generation += 1
            $0.isBusy = true
        }
    }

    package func update(isBusy: Bool) {
        state.withLock { $0.isBusy = isBusy }
    }
}
