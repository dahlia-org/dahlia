import DahliaFoundation
import GRDB

package enum DahliaAccountConnectionsMigration {
    package static func migrate(in db: Database) throws {
        guard try !db.tableExists("dahlia_account_connections") else { return }
        try db.create(table: "dahlia_account_connections") { table in
            table.primaryKey("id", .blob)
            table.column("origin", .text).notNull().unique()
            table.column("clientID", .text).notNull()
            table.column("createdAt", .datetime).notNull()
        }
    }
}
