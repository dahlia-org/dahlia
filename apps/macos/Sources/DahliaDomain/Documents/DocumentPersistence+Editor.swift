import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension DocumentPersistence {
    nonisolated func recoveryChanges(meetingID: UUID) -> AsyncThrowingStream<Int, any Error> {
        databaseProjection(in: dbQueue, observation: ValueObservation.tracking { db in
            try Int.fetchOne(
                db,
                sql: "SELECT count(*) FROM document_recoveries WHERE documentId = (SELECT id FROM documents WHERE meetingId = ? AND kind = 'notes')",
                arguments: [meetingID]
            ) ?? 0
        }.removeDuplicates())
    }

    func markAccessed(meetingID: UUID, at date: Date = .now) async throws {
        try await dbQueue.write { db in
            try db.execute(sql: "UPDATE documents SET lastAccessedAt = ? WHERE meetingId = ? AND kind = 'notes'", arguments: [date, meetingID])
        }
    }

    func hasPendingUpdates(meetingID: UUID) async throws -> Bool {
        try await dbQueue.read { db in
            try DocumentUpdateRecord.filter(Column("documentId") == DocumentRecord.notes(in: db, meetingID: meetingID)?.id)
                .filter(Column("pending") == true).fetchCount(db) > 0
        }
    }

    func legacyText(meetingID: UUID) async throws -> String {
        try await dbQueue.read { db in
            let copies = try DocumentPrivateCopyRecord.filter(Column("meetingId") == meetingID).filter(Column("kind") == "notes")
                .order(Column("updatedAt").desc).fetchAll(db)
            if !copies.isEmpty { return copies.map(\.text).joined(separator: "\n\n") }
            let imported = try Bool.fetchOne(
                db,
                sql: "SELECT EXISTS(SELECT 1 FROM document_legacy_imports WHERE meetingId = ?)",
                arguments: [meetingID]
            ) ?? false
            return imported ? "" : try MeetingNoteRecord.fetchOne(db, key: meetingID)?.text ?? ""
        }
    }
}
