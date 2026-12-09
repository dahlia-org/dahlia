import Foundation
import Synchronization

/// Session completion publishes its outcome before another clock tick can enqueue a notice.
package final class AgentNoticeCooldown: Sendable {
    package static let retryInterval: TimeInterval = 600
    private let retryAt = Mutex<[String: Date]>([:])

    package init() {}

    package func isDue(_ agentID: String, now: Date) -> Bool {
        retryAt.withLock { $0[agentID].map { $0 <= now } ?? true }
    }

    package func finish(_ agentID: String, completed: Bool, hasUndecidedEvents: Bool, now: Date = .now) {
        retryAt.withLock {
            $0[agentID] = !completed || hasUndecidedEvents ? now.addingTimeInterval(Self.retryInterval) : nil
        }
    }

    package func remove(_ agentID: String) {
        retryAt.withLock { $0[agentID] = nil }
    }
}
