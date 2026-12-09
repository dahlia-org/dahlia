import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct MeetingEditQueueTests {
        @Test
        func duplicateCreationKeepsOneMeetingAndNewestNote() async throws {
            let (database, meeting) = try fixture()
            let queue = MeetingEditQueue()
            var creations = 0
            let first = queue.submit(.init(
                id: meeting.id, database: database.dataStore, draft: .init(meeting: meeting),
                note: .init(meetingId: meeting.id, text: "first", createdAt: meeting.createdAt, updatedAt: .now),
                completion: { if $0.created { creations += 1 } }
            ))
            let second = queue.submit(.init(
                id: meeting.id, database: database.dataStore, draft: .init(meeting: meeting),
                note: .init(meetingId: meeting.id, text: "second", createdAt: .now, updatedAt: .now),
                completion: { if $0.created { creations += 1 } }
            ))
            #expect(await first.value != nil)
            #expect(await second.value != nil)
            #expect(await queue.drain() == nil)
            let saved = try await database.dbQueue.read { db in
                try (MeetingRecord.fetchCount(db), MeetingNoteRecord.fetchOne(db, key: meeting.id))
            }
            #expect(saved.0 == 1)
            #expect(saved.1?.text == "second")
            #expect(saved.1?.createdAt == meeting.createdAt)
            #expect(creations == 1)
        }

        @Test
        func failedCreationAndNoteAreRetainedUntilRetry() async throws {
            let (database, meeting) = try fixture()
            try await database.dbQueue.write { db in
                try db.execute(sql: "CREATE TRIGGER fail_note BEFORE INSERT ON notes BEGIN SELECT RAISE(ABORT, 'test failure'); END")
            }
            let queue = MeetingEditQueue()
            var completed = false
            let save = queue.submit(.init(
                id: meeting.id, database: database.dataStore, draft: .init(meeting: meeting),
                note: .init(meetingId: meeting.id, text: "retained", createdAt: .now, updatedAt: .now),
                completion: { _ in completed = true }
            ))
            #expect(await save.value == nil)
            #expect(!completed)
            #expect(queue.retainedNote(for: meeting.id)?.text == "retained")
            #expect(await queue.drain() != nil)
            #expect(try await database.dbQueue.read(MeetingRecord.fetchCount) == 0)
            try await database.dbQueue.write { db in try db.execute(sql: "DROP TRIGGER fail_note") }
            #expect(await queue.drain() == nil)
            #expect(completed)
            #expect(queue.retainedNote(for: meeting.id) == nil)
            #expect(try await database.dbQueue.read { try MeetingNoteRecord.fetchOne($0, key: meeting.id)?.text } == "retained")
        }

        @Test
        func newerAcceptedEditWinsOverAnOlderRetrySnapshot() async throws {
            let (database, first) = try fixture()
            let second = MeetingRecord(id: .v7(), workspaceId: first.workspaceId, name: "Second", createdAt: .now, updatedAt: .now)
            try await database.dbQueue.write { db in
                try db.execute(sql: "CREATE TRIGGER fail_note BEFORE INSERT ON notes BEGIN SELECT RAISE(ABORT, 'test failure'); END")
            }
            let queue = MeetingEditQueue()
            func secondEdit(_ text: String) -> MeetingEditQueue.Edit {
                .init(
                    id: second.id, database: database.dataStore, draft: .init(meeting: second),
                    note: .init(meetingId: second.id, text: text, createdAt: .now, updatedAt: .now), completion: { _ in }
                )
            }
            let save = queue.submit(.init(
                id: first.id, database: database.dataStore, draft: .init(meeting: first),
                note: .init(meetingId: first.id, text: "first", createdAt: .now, updatedAt: .now),
                completion: { _ in queue.submit(secondEdit("latest")) }
            ))
            #expect(await save.value == nil)
            #expect(await queue.submit(secondEdit("old")).value == nil)
            try await database.dbQueue.write { db in try db.execute(sql: "DROP TRIGGER fail_note") }
            #expect(await queue.drain() == nil)
            #expect(try await database.dbQueue.read { try MeetingNoteRecord.fetchOne($0, key: second.id)?.text } == "latest")
        }

        private func fixture() throws -> (AppDatabaseManager, MeetingRecord) {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: "/tmp/meeting-edits", name: "Test", createdAt: .now, lastOpenedAt: .now)
            try database.dbQueue.write { try workspace.insert($0) }
            return (
                database,
                .init(id: .v7(), workspaceId: workspace.id, name: "Draft", createdAt: Date(timeIntervalSince1970: 1234), updatedAt: .now)
            )
        }
    }
#endif
