@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import DahliaStorage
    import Foundation
    import GRDB
    import Testing

    struct StoredValueCompatibilityTests {
        @Test
        func workspaceAndSessionValuesKeepTheirDatabaseEncoding() throws {
            let engine = try DatabaseEngine(path: ":memory:")
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let workspace = WorkspaceRecord(id: UUID.v7(), name: "Existing workspace", createdAt: now, lastOpenedAt: now)
            let meeting = MeetingRecord(id: UUID.v7(), workspaceId: workspace.id, name: "Existing meeting", createdAt: now, updatedAt: now)
            let session = RecordingSessionRecord(
                id: UUID.v7(), meetingId: meeting.id, startedAt: now, offsetSeconds: 12,
                createdAt: now, updatedAt: now, transcriptionMode: .realtime
            )
            try engine.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                try session.insert(db)
                #expect(try WorkspaceRecord.fetchOne(db, key: workspace.id) == workspace)
                #expect(try RecordingSessionRecord.fetchOne(db, key: session.id) == session)
                try db.execute(sql: "UPDATE meetings SET status = 'RECORDING' WHERE id = ?", arguments: [meeting.id])
                #expect(try MeetingRecord.fetchOne(db, key: meeting.id)?.status == .ready)
            }
        }

        @Test
        func insertedDocumentUpdateRetainsItsGeneratedSequence() throws {
            let database = try DatabaseQueue()
            try database.write { db in
                try db.execute(sql: """
                CREATE TABLE document_updates (
                    id INTEGER PRIMARY KEY, documentId BLOB NOT NULL, payload TEXT NOT NULL,
                    pending BOOLEAN NOT NULL, createdAt DATETIME NOT NULL
                )
                """)
                var update = DocumentUpdateRecord(documentId: UUID.v7(), payload: "accepted update", pending: true, createdAt: .now)
                try update.insert(db)
                let sequence = try #require(update.id)
                let saved = try #require(try DocumentUpdateRecord.fetchOne(db, key: sequence))
                #expect(saved.id == sequence)
                #expect(saved.payload == update.payload && saved.pending)
            }
        }
    }
#endif
