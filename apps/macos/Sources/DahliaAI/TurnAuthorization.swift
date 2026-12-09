import Foundation
import os

/// Revocation crosses execution actors synchronously, before cancellation cleanup is scheduled.
package final class TurnAuthorization: Sendable {
    private let active = OSAllocatedUnfairLock(initialState: true)

    package init() {}
    package var isActive: Bool { active.withLock { $0 } }
    package func revoke() { active.withLock { $0 = false } }
    package func requireActive() throws {
        guard isActive else { throw CancellationError() }
    }
}
