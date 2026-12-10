import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Workspace records and their transactional settings; file cleanup remains with the deletion workflow.
package struct WorkspaceStore: Sendable {
    let dbQueue: any WriteDatabase

    package init(database: any WriteDatabase) { dbQueue = database }

    // MARK: - Workspaces

    package func fetchLatestLocalAccountWorkspace() async throws -> WorkspaceRecord? {
        try await dbQueue.read { db in
            try WorkspaceRecord
                .order(Column("lastOpenedAt").desc, Column("id"))
                .fetchOne(db)
        }
    }

    /// 全ワークスペースを最終オープン日時の降順で取得する。
    package func fetchAllWorkspaces() throws -> [WorkspaceRecord] {
        try dbQueue.read { db in
            try WorkspaceRecord.order(Column("lastOpenedAt").desc).fetchAll(db)
        }
    }

    /// UI をブロックせず、全ワークスペースを最終オープン日時の降順で取得する。
    package func fetchAllWorkspacesAsync() async throws -> [WorkspaceRecord] {
        try await dbQueue.read { db in
            try WorkspaceRecord.order(Column("lastOpenedAt").desc).fetchAll(db)
        }
    }

    /// 最後にオープンしたワークスペースを取得する。
    package func fetchLastOpenedWorkspace() throws -> WorkspaceRecord? {
        try dbQueue.read { db in
            try WorkspaceRecord
                .filter(Column("lastOpenedAt") != Date.distantPast)
                .order(Column("lastOpenedAt").desc)
                .fetchOne(db)
        }
    }

    /// ワークスペースを登録する。
    package func insertWorkspace(_ workspace: WorkspaceRecord) throws {
        try dbQueue.write { db in
            try workspace.insert(db)
        }
    }

    /// UI をブロックせず、ワークスペースを登録する。
    package func insertWorkspaceAsync(_ workspace: WorkspaceRecord) async throws {
        try await dbQueue.write { db in
            try workspace.insert(db)
        }
    }

    /// ワークスペースの表示名を更新する。
    package func updateWorkspaceName(id: UUID, name: String, appearance: ProjectAppearance? = nil) async throws -> WorkspaceRecord? {
        try await dbQueue.write { db in
            guard var workspace = try WorkspaceRecord.fetchOne(db, key: id) else { return nil }
            workspace.name = name
            if let appearance { workspace.appearance = appearance }
            try workspace.update(db)
            return workspace
        }
    }

    /// Device-local export folder. This never produces a Server transaction.
    @concurrent
    package func updateWorkspacePath(id: UUID, path: String?) async throws -> WorkspaceRecord? {
        guard let workspace = try await dbQueue.read({ try WorkspaceRecord.fetchOne($0, key: id) }) else { return nil }
        return try DahliaWorkspaceMutationLock.withWritableDirectoryLock(workspaceURL: workspace.url, workspaceID: id) {
            try updateWorkspacePath(workspace: workspace, path: path)
        }
    }

    private func updateWorkspacePath(workspace expected: WorkspaceRecord, path: String?) throws -> WorkspaceRecord? {
        try dbQueue.write { db in
            guard var workspace = try WorkspaceRecord.fetchOne(db, key: expected.id) else { return nil }
            guard workspace.path == expected.path else { throw TextContentError.changed }
            guard workspace.path != path else { return workspace }
            workspace.path = path
            try workspace.update(db)
            try db.execute(
                sql: """
                DELETE FROM summary_exports
                WHERE type = ?
                  AND meetingId IN (SELECT id FROM meetings WHERE workspace_id = ?)
                """,
                arguments: [SummaryExportType.workspace.rawValue, expected.id]
            )
            return workspace
        }
    }

    /// The app's account's oldest workspace, or `created` inserted when it has none.
    package func accountWorkspace(creating created: WorkspaceRecord) async throws -> WorkspaceRecord {
        try await dbQueue.write { db in
            if let existing = try WorkspaceRecord
                .order(Column("createdAt"), Column("id"))
                .fetchOne(db) {
                return existing
            }
            try created.insert(db)
            return created
        }
    }

    package func updateWorkspaceOutputLanguage(
        id: UUID,
        language: SummaryLanguage,
        expected: SummaryLanguage? = nil,
        isCurrent: @escaping @Sendable () -> Bool = { true }
    ) async throws -> WorkspaceRecord? {
        try await dbQueue.write { db in
            try Task.checkCancellation()
            guard var workspace = try WorkspaceRecord.fetchOne(db, key: id) else { return nil }
            if let expected, workspace.generationSettings.outputLanguage != expected { return nil }
            guard isCurrent() else { return nil }
            guard workspace.generationSettings.outputLanguage != language else { return workspace }
            workspace.generationSettings.outputLanguage = language
            try workspace.update(db)
            return workspace
        }
    }

    package func updateWorkspaceAISettings(_ settings: WorkspaceAISettingsSnapshot) async throws -> WorkspaceRecord? {
        try await dbQueue.write { db in
            guard var workspace = try WorkspaceRecord.fetchOne(db, key: settings.workspaceID) else { return nil }
            settings.applyAISettings(to: &workspace)
            try workspace.update(db)
            return workspace
        }
    }

    package func backfillWorkspaceAISettings(_ settings: WorkspaceAISettingsLegacyValues) async throws {
        try await dbQueue.write { db in
            var workspaces = try WorkspaceRecord.filter(Column("aiSettingsBackfilled") == false).fetchAll(db)
            for index in workspaces.indices {
                settings.apply(to: &workspaces[index])
                workspaces[index].aiSettingsBackfilled = true
                try workspaces[index].update(db)
            }
        }
    }

    package func validateDeletion(id: UUID) throws {
        try dbQueue.writer.writeWithoutTransaction { db in
            try db.inTransaction {
                try Self.deleteWorkspaceRows(id: id, in: db)
                return .rollback
            }
        }
    }

    package func deleteRows(id: UUID) throws {
        try dbQueue.write { try Self.deleteWorkspaceRows(id: id, in: $0) }
    }

    static func deleteWorkspaceRows(id: UUID, in db: Database) throws {
        let projects = try ProjectRecord.fetchResolvedAll(workspaceId: id, in: db)
            .sorted {
                $0.path.split(separator: "/").count > $1.path.split(separator: "/").count
            }
        for project in projects {
            _ = try ProjectRecord.deleteOne(db, key: project.id)
        }
        _ = try WorkspaceRecord.deleteOne(db, key: id)
    }

    /// UI をブロックせず、ワークスペースの最終オープン日時を更新する。
    package func updateWorkspaceLastOpened(id: UUID) async throws -> WorkspaceRecord? {
        try await dbQueue.write { db in
            guard var record = try WorkspaceRecord.fetchOne(db, key: id) else { return nil }
            record.lastOpenedAt = .now
            try record.update(db)
            return record
        }
    }

}
