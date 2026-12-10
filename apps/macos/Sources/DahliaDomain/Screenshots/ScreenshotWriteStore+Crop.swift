import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension ScreenshotWriteStore {
    /// Coordinates are relative to the immutable original, never the currently displayed crop.
    @concurrent
    func updateCrop(of expected: MeetingScreenshotRecord, to cropRect: ScreenshotCropRect?) async throws -> MeetingScreenshotRecord {
        guard cropRect == nil || cropRect?.validated == cropRect else { throw ScreenshotContentError.integrityFailure }
        let workspace = try await database.read { db in
            guard let meeting = try MeetingRecord.fetchOne(db, key: expected.meetingId),
                  let workspace = try WorkspaceRecord.fetchOne(db, key: meeting.workspaceId) else { throw ScreenshotContentError.deleted }
            return workspace
        }
        return try DahliaWorkspaceMutationLock.withWritableDirectoryLock(workspaceURL: workspace.url, workspaceID: workspace.id) {
            try updateCrop(of: expected, to: cropRect, workspace: workspace)
        }
    }

    private func updateCrop(
        of expected: MeetingScreenshotRecord, to cropRect: ScreenshotCropRect?, workspace: WorkspaceRecord
    ) throws -> MeetingScreenshotRecord {
        try database.write { db in
            guard var current = try MeetingScreenshotRecord.fetchOne(db, key: expected.id),
                  current.meetingId == expected.meetingId,
                  current.originalFileId == expected.originalFileId,
                  current.contentHash == expected.contentHash,
                  current.cropRect == expected.cropRect else { throw ScreenshotContentError.integrityFailure }
            guard var file = try FileRecord.fetchOne(db, key: current.originalFileId),
                  let meeting = try MeetingRecord.fetchOne(db, key: current.meetingId),
                  file.workspaceId == meeting.workspaceId, meeting.workspaceId == workspace.id,
                  let currentWorkspace = try WorkspaceRecord.fetchOne(db, key: workspace.id),
                  currentWorkspace.path == workspace.path else { throw ScreenshotContentError.deleted }
            guard current.cropRect != cropRect else { return current }
            file.metadata.cropRect = cropRect
            file.updatedAt = Date()
            try file.update(db)
            try db.execute(sql: "UPDATE file_text_bodies SET ocrText = NULL, caption = NULL WHERE fileId = ?", arguments: [file.id])
            let generation = try Int.fetchOne(db, sql: "SELECT indexGeneration FROM search_index_state WHERE indexKind = 'fts'") ?? 0
            let ids = try UUID.fetchAll(db, sql: "SELECT id FROM meeting_attachments WHERE fileId = ?", arguments: [file.id])
            for id in ids {
                try indexScreenshotDocument(id: id, generation: generation, in: db)
                try db.execute(sql: """
                INSERT INTO jobs_background(indexKind, targetKind, targetKey, priority, availableAt, updatedAt)
                VALUES('fts', 'screenshotAnalysis', ?, -10, ?, ?)
                ON CONFLICT(indexKind, targetKind, targetKey) DO UPDATE SET
                    generation = generation + 1, status = 'pending', attempts = 0,
                    availableAt = excluded.availableAt, updatedAt = excluded.updatedAt,
                    claimedAt = NULL, leaseExpiresAt = NULL, lastErrorCode = NULL
                """, arguments: [id, Date(), Date()])
            }
            current.cropRect = cropRect
            current.ocrText = nil
            current.caption = nil
            return current.metadataOnly()
        }
    }
}
