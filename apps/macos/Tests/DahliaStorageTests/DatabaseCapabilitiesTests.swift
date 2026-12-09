#if canImport(Testing)
    import DahliaStorage
    import GRDB
    import Testing

    struct DatabaseCapabilitiesTests {
        private enum Failure: Error { case rollback }

        @Test func synchronousWriteRollsBackOnFailure() throws {
            let database: any WriteDatabase = try DatabaseQueue()
            try database.write { try $0.execute(sql: "CREATE TABLE values_under_test (value INTEGER)") }
            #expect(throws: Failure.self) {
                try database.write { db in
                    try db.execute(sql: "INSERT INTO values_under_test VALUES (1)")
                    throw Failure.rollback
                }
            }
            let reader: any ReadDatabase = database
            #expect(try reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM values_under_test") } == 0)
            #expect(reader.identity == database.identity)
        }

        @Test func engineAndNativeConnectionShareIdentity() throws {
            let engine = try DatabaseEngine(path: ":memory:")
            #expect(engine.identity == ObjectIdentifier(engine.dbQueue))
        }

        @Test func asynchronousWriteRollsBackOnFailure() async throws {
            let database: any WriteDatabase = try DatabaseQueue()
            try await database.write { try $0.execute(sql: "CREATE TABLE values_under_test (value INTEGER)") }
            await #expect(throws: Failure.self) {
                try await database.write { db in
                    try db.execute(sql: "INSERT INTO values_under_test VALUES (1)")
                    throw Failure.rollback
                }
            }
            let reader: any ReadDatabase = database
            let count = try await reader.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM values_under_test") }
            #expect(count == 0)
        }
    }
#endif
