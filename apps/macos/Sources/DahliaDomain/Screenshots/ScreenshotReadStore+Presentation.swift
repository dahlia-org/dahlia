import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension ScreenshotReadStore {
    func analysisState(id: UUID, analysisEnabled: Bool) async throws -> ScreenshotOCRState {
        try await database.read { db in
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT ocrText, caption FROM meeting_images WHERE id = ?",
                arguments: [id]
            ), let text: String = row["ocrText"], let caption: String = row["caption"] {
                return .completed(ocrText: text, caption: caption)
            }
            guard analysisEnabled else { return .remote(ocrText: nil, caption: nil, state: .empty) }
            guard let row = try Row.fetchOne(
                db,
                sql: """
                SELECT status, attempts FROM jobs_background
                WHERE indexKind = 'fts' AND targetKind = 'screenshotAnalysis' AND targetKey = ?
                """,
                arguments: [id]
            ) else { return .remote(ocrText: nil, caption: nil, state: .empty) }
            let attempts: Int = row["attempts"]
            if attempts >= 5 { return .failed }
            let status: String = row["status"]
            return status == "processing" ? .processing : .pending

        }
    }

    func contains(id: UUID, meetingID: UUID? = nil, workspaceID: UUID) async throws -> Bool {
        try await database.read { db in
            try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM meeting_images s JOIN meetings m ON m.id = s.meetingId
            WHERE s.id = ? AND (? IS NULL OR s.meetingId = ?) AND m.workspace_id = ?)
            """, arguments: [id, meetingID, meetingID, workspaceID]) ?? false
        }
    }
}
