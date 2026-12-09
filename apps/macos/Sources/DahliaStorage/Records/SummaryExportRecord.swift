import DahliaFoundation
import Foundation
import GRDB

extension SummaryExportRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "summary_exports"

    package static func fetchOne(
        meetingId: UUID,
        type: SummaryExportType,
        in db: Database
    ) throws -> Self? {
        try filter(Column("meetingId") == meetingId)
            .filter(Column("type") == type)
            .fetchOne(db)
    }

    package static func setURL(
        _ url: String?,
        meetingId: UUID,
        type: SummaryExportType,
        updatedAt: Date = .now,
        in db: Database
    ) throws {
        guard let url = url?.nilIfBlank else {
            _ = try filter(Column("meetingId") == meetingId)
                .filter(Column("type") == type)
                .deleteAll(db)
            return
        }
        let existing = try fetchOne(meetingId: meetingId, type: type, in: db)
        try Self(
            meetingId: meetingId,
            type: type,
            url: url,
            createdAt: existing?.createdAt ?? updatedAt,
            updatedAt: updatedAt
        ).save(db)
    }

    package static func renameWorkspacePathsByPrefix(
        oldPrefix: String,
        newPrefix: String,
        workspaceId: UUID,
        in db: Database
    ) throws {
        let records = try fetchAll(
            db,
            sql: """
            SELECT summary_exports.*
            FROM summary_exports
            JOIN meetings ON meetings.id = summary_exports.meetingId
            WHERE summary_exports.type = ? AND meetings.workspace_id = ?
            """,
            arguments: [SummaryExportType.workspace, workspaceId]
        )

        for var record in records {
            guard let relativePath = record.workspaceRelativePath,
                  relativePath == oldPrefix || relativePath.hasPrefix(oldPrefix + "/"),
                  let newURL = workspaceURL(relativePath: newPrefix + relativePath.dropFirst(oldPrefix.count))
            else { continue }
            record.url = newURL
            record.updatedAt = Date.now
            try record.update(db)
        }
    }

    package static func renameWorkspacePath(
        from oldPath: String,
        to newPath: String,
        workspaceId: UUID,
        in db: Database
    ) throws {
        guard let oldURL = workspaceURL(relativePath: oldPath),
              let newURL = workspaceURL(relativePath: newPath) else { return }
        try db.execute(
            sql: """
            UPDATE summary_exports
            SET url = ?, updatedAt = ?
            WHERE type = ?
              AND url = ?
              AND meetingId IN (SELECT id FROM meetings WHERE workspace_id = ?)
            """,
            arguments: [newURL, Date.now, SummaryExportType.workspace, oldURL, workspaceId]
        )
    }

    package static func clearWorkspacePath(_ relativePath: String, workspaceId: UUID, in db: Database) throws {
        guard let url = workspaceURL(relativePath: relativePath) else { return }
        try db.execute(
            sql: """
            DELETE FROM summary_exports
            WHERE type = ?
              AND url = ?
              AND meetingId IN (SELECT id FROM meetings WHERE workspace_id = ?)
            """,
            arguments: [SummaryExportType.workspace, url, workspaceId]
        )
    }
}
