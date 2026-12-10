import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Saves derived image text and its search projection in the same transaction.
package struct ScreenshotWriteStore: Sendable {
    let database: any WriteDatabase

    package init(database: any WriteDatabase) {
        self.database = database
    }

    package func storeAnalyses(_ results: [ScreenshotAnalysis], generation: Int, job: SearchIndexJob? = nil) async throws {
        try await database.write { db in
            if let job {
                guard try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM jobs_background
                WHERE indexKind = 'fts' AND targetKind = ? AND targetKey = ?
                  AND generation = ? AND status = 'processing')
                """, arguments: [job.targetKind, job.targetID, job.generation]) == true else { return }
            }
            for result in results {
                guard let existing = try MeetingScreenshotRecord.fetchOne(db, key: result.screenshotID),
                      try MeetingRecord.exists(db, key: existing.meetingId) else { continue }
                guard existing.remoteReference == nil || existing.localReference != nil,
                      (try? TextContentAccess.requireComplete(
                          entity: .file, id: existing.originalFileId, in: db
                      )) != nil,
                      try TextContentAccess.availability(
                          entity: .file, id: existing.originalFileId, in: db
                      ).state != .stale else { continue }
                try db.execute(
                    sql: """
                    INSERT INTO file_text_bodies(ocrText, caption, fileId)
                    VALUES (?, ?, (SELECT fileId
                    FROM meeting_attachments
                    WHERE id = ?))
                    ON CONFLICT(fileId) DO UPDATE SET ocrText = excluded.ocrText, caption = excluded.caption
                    """,
                    arguments: [result.ocrText, result.caption, result.screenshotID]
                )
                try indexScreenshotDocument(id: result.screenshotID, generation: generation, in: db)
            }
        }
    }

}
