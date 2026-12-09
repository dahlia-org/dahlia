import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct WorkspaceSummaryPathSynchronizer {
    package let dbQueue: any DatabaseWriter
    package let workspaceId: UUID

    package func renamePath(from oldPath: String, to newPath: String) throws {
        try dbQueue.write { db in
            try SummaryExportRecord.renameWorkspacePath(
                from: oldPath,
                to: newPath,
                workspaceId: workspaceId,
                in: db
            )
        }
    }

    package func renamePathsByPrefix(oldPrefix: String, newPrefix: String) throws {
        try dbQueue.write { db in
            try renamePathsByPrefix(oldPrefix: oldPrefix, newPrefix: newPrefix, in: db)
        }
    }

    package func renamePathsByPrefix(oldPrefix: String, newPrefix: String, in db: Database) throws {
        try SummaryExportRecord.renameWorkspacePathsByPrefix(
            oldPrefix: oldPrefix,
            newPrefix: newPrefix,
            workspaceId: workspaceId,
            in: db
        )
    }

    package func clearRemovedPaths(_ relativePaths: [String]) throws {
        guard !relativePaths.isEmpty else { return }
        try dbQueue.write { db in
            for relativePath in relativePaths {
                try SummaryExportRecord.clearWorkspacePath(relativePath, workspaceId: workspaceId, in: db)
            }
        }
    }

    package func clearRemovedPathPrefixes(_ prefixes: [String]) throws {
        guard !prefixes.isEmpty else { return }
        try dbQueue.write { db in
            let rows = try SummaryExportRecord.fetchAll(
                db,
                sql: """
                SELECT summary_exports.*
                FROM summary_exports
                JOIN meetings ON meetings.id = summary_exports.meetingId
                WHERE summary_exports.type = ? AND meetings.workspace_id = ?
                """,
                arguments: [SummaryExportType.workspace, workspaceId]
            )
            let paths = Set(rows.compactMap(\.workspaceRelativePath))
            for path in paths {
                guard prefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else {
                    continue
                }
                try SummaryExportRecord.clearWorkspacePath(path, workspaceId: workspaceId, in: db)
            }
        }
    }

    package init(dbQueue: any DatabaseWriter, workspaceId: UUID) {
        self.dbQueue = dbQueue
        self.workspaceId = workspaceId
    }
}
