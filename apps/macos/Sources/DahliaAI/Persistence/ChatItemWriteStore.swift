import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package enum ChatItemWriteStore {
    package static func append(_ items: [JSONValue], threadID: String, runID: UUID? = nil, inferRunID: Bool = true, in db: Database) throws {
        let owner = try runID ?? (inferRunID ? ChatRunRecord.fetchOne(
            db,
            sql: "SELECT * FROM chat_runs WHERE threadID=? AND status IN ('running','waitingForUser') ORDER BY createdAt DESC LIMIT 1",
            arguments: [threadID]
        )?.id : nil)
        var seq = try Int64.fetchOne(db, sql: "SELECT MAX(seq) FROM chat_items WHERE threadID = ?", arguments: [threadID]) ?? -1
        for item in items {
            seq += 1
            try ChatItemRecord(
                id: .v7(),
                threadID: threadID,
                seq: seq,
                data: String(decoding: JSONEncoder().encode(item), as: UTF8.self),
                createdAt: .now, runID: owner
            ).insert(db)
        }
    }
}
