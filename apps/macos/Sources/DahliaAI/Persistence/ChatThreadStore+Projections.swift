import DahliaDomain
import DahliaStorage
import Foundation
import GRDB

package extension ChatThreadStore {
    func shelfChanges(accountID: String) -> AsyncThrowingStream<(active: Int, settled: Int, revision: Int64), any Error> {
        databaseProjection(in: dbQueue) { db in
            let counts = try Self.threadCounts(accountID: accountID, in: db)
            let revision = try Int64.fetchOne(db, sql: "SELECT revision FROM chat_settled_state WHERE id=1") ?? 0
            return (active: counts.active, settled: counts.settled, revision: revision)
        }
    }
}
