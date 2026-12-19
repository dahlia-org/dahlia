import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension AgentInboxService {
    func openItemCountChanges() -> AsyncThrowingStream<[String: Int], any Error> {
        databaseProjection(
            in: dbQueue,
            invalidation: ValueObservation.tracking(region: AgentRecord.all(), AgentItemRecord.all(), fetch: { _ in () }),
            fetch: AgentInboxProjection.openItemCounts(in:)
        )
    }

    func itemChanges(limit: Int) -> AsyncThrowingStream<AgentInboxProjection.Snapshot, any Error> {
        databaseProjection(
            in: dbQueue,
            invalidation: ValueObservation.tracking(region: AgentRecord.all(), AgentItemRecord.all(), AgentTaskRecord.all(), fetch: { _ in () }),
            fetch: { try AgentInboxProjection.inboxSnapshot(limit: limit, in: $0) }
        )
    }

    func taskChanges() -> AsyncThrowingStream<Void, any Error> {
        databaseProjection(in: dbQueue, observation: ValueObservation.tracking(region: AgentTaskRecord.all(), fetch: { _ in () }))
    }
}
