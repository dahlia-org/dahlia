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
            fetch: Self.openItemCounts(in:)
        )
    }

    func panelChanges(agentID: String, limit: Int) -> AsyncThrowingStream<PanelSnapshot, any Error> {
        databaseProjection(
            in: dbQueue,
            invalidation: ValueObservation.tracking(region: AgentItemRecord.all(), AgentTaskRecord.all(), fetch: { _ in () }),
            fetch: { try Self.panelSnapshot(agentID: agentID, limit: limit, in: $0) }
        )
    }

    func taskChanges() -> AsyncThrowingStream<Void, any Error> {
        databaseProjection(in: dbQueue, observation: ValueObservation.tracking(region: AgentTaskRecord.all(), fetch: { _ in () }))
    }
}
