import DahliaFoundation
import Foundation
import GRDB

extension ProjectRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "projects"

    package static func fetchResolved(id: UUID, in db: Database) throws -> Self? {
        guard let record = try fetchOne(db, key: id) else { return nil }
        return try fetchResolvedAll(workspaceId: record.workspaceId, in: db).first { $0.id == id }
    }

    package static func fetchAll(workspaceId: UUID, in db: Database) throws -> [Self] {
        try filter(Column("workspace_id") == workspaceId).fetchAll(db)
    }

    package static func fetchResolvedAll(workspaceId: UUID, in db: Database) throws -> [Self] {
        var records = try fetchAll(workspaceId: workspaceId, in: db)
        let paths = resolvedPaths(records)
        for index in records.indices {
            records[index].resolvedPath = paths[records[index].id]
        }
        return records.sorted {
            if $0.path == $1.path { return $0.id.uuidString < $1.id.uuidString }
            return $0.path.utf8.lexicographicallyPrecedes($1.path.utf8)
        }
    }

    package static func hierarchy(projectId: UUID, workspaceId: UUID, in db: Database) throws -> [Self] {
        let records = try fetchResolvedAll(workspaceId: workspaceId, in: db)
        return hierarchy(projectId: projectId, records: records)
    }

    package static func incrementRevisions(_ ids: Set<UUID>, in db: Database) throws {
        guard !ids.isEmpty else { return }
        _ = try filter(ids.contains(Column("id")))
            .updateAll(db, Column("revision").set(to: Column("revision") + 1))
    }
}
