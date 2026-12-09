import Foundation
import GRDB

package extension SearchIndexStore {
    struct SettingsSnapshot: Sendable {
        package let phase: String
        package let completedCount: Int
        package let totalCount: Int
        package let pendingJobCount: Int
        package let processingJobCount: Int
        package let lastErrorCode: String?
        package let lastImageAnalysisError: String?
    }

    func settingsSnapshot() async throws -> SettingsSnapshot {
        try await dbQueue.read { db -> SettingsSnapshot in
            let state = try Row.fetchOne(db, sql: "SELECT * FROM search_index_state WHERE indexKind = 'fts'")
            return try SettingsSnapshot(
                phase: state?["phase"] ?? "pending",
                completedCount: state?["completedCount"] ?? 0,
                totalCount: state?["totalCount"] ?? 0,
                pendingJobCount: Int.fetchOne(
                    db,
                    sql: """
                    SELECT COUNT(*) FROM jobs_background WHERE indexKind = 'fts'
                      AND status = 'pending' AND attempts < 5
                    """
                ) ?? 0,
                processingJobCount: Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM jobs_background WHERE indexKind = 'fts' AND status = 'processing'"
                ) ?? 0,
                lastErrorCode: state?["lastErrorCode"] ?? (String.fetchOne(
                    db,
                    sql: """
                    SELECT lastErrorCode FROM jobs_background
                    WHERE indexKind = 'fts' AND targetKind != 'screenshotAnalysis' AND lastErrorCode IS NOT NULL
                    ORDER BY updatedAt DESC LIMIT 1
                    """
                )),
                lastImageAnalysisError: String.fetchOne(
                    db,
                    sql: """
                    SELECT lastErrorCode FROM jobs_background
                    WHERE indexKind = 'fts' AND targetKind = 'screenshotAnalysis' AND lastErrorCode IS NOT NULL
                    ORDER BY updatedAt DESC LIMIT 1
                    """
                )
            )
        }
    }
}
