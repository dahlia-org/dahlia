import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct ProjectStore: Sendable {
    private let dbQueue: any WriteDatabase
    package init(dbQueue: any WriteDatabase) { self.dbQueue = dbQueue }

    package struct MeetingMoveCandidate {
        package let meetingId: UUID
        package let projectId: UUID?
        package let hasWorkspaceExport: Bool
        package let workspaceRelativePath: String?
    }

    package struct MeetingWorkspaceExportUpdate {
        package let meetingId: UUID
        package let relativePath: String?
        package init(meetingId: UUID, relativePath: String?) {
            self.meetingId = meetingId
            self.relativePath = relativePath
        }

    }

    package static func updateWorkspaceExports(
        _ updates: [MeetingWorkspaceExportUpdate],
        forMeetingIds meetingIds: Set<UUID>,
        in db: Database
    ) throws {
        let existingRecords = try SummaryExportRecord
            .filter(meetingIds.contains(Column("meetingId")))
            .filter(Column("type") == SummaryExportType.workspace)
            .fetchAll(db)
        let existingByMeetingId = Dictionary(uniqueKeysWithValues: existingRecords.map { ($0.meetingId, $0) })
        let updatedAt = Date.now

        for update in updates where meetingIds.contains(update.meetingId) {
            guard let url = update.relativePath.flatMap(SummaryExportRecord.workspaceURL(relativePath:)) else {
                if let existing = existingByMeetingId[update.meetingId] {
                    _ = try existing.delete(db)
                }
                continue
            }
            try SummaryExportRecord(
                meetingId: update.meetingId,
                type: .workspace,
                url: url,
                createdAt: existingByMeetingId[update.meetingId]?.createdAt ?? updatedAt,
                updatedAt: updatedAt
            ).save(db)
        }
    }

    package func fetchMeetingMoveCandidates(ids: Set<UUID>, workspaceId: UUID) throws -> [MeetingMoveCandidate] {
        guard !ids.isEmpty else { return [] }
        return try dbQueue.read { db in
            let meetings = try MeetingRecord
                .filter(ids.contains(Column("id")))
                .filter(Column("workspace_id") == workspaceId)
                .fetchAll(db)
            let workspaceExports = try SummaryExportRecord
                .filter(ids.contains(Column("meetingId")))
                .filter(Column("type") == SummaryExportType.workspace)
                .fetchAll(db)
            let workspaceExportsByMeetingId = Dictionary(uniqueKeysWithValues: workspaceExports.map { ($0.meetingId, $0) })

            return meetings.map { meeting in
                let workspaceExport = workspaceExportsByMeetingId[meeting.id]
                return MeetingMoveCandidate(
                    meetingId: meeting.id,
                    projectId: meeting.projectId,
                    hasWorkspaceExport: workspaceExport != nil,
                    workspaceRelativePath: workspaceExport?.workspaceRelativePath
                )
            }
        }
    }

    package func externalWorkspaceSummaryPaths(
        movingMeetingIds: Set<UUID>,
        workspaceId: UUID
    ) throws -> [String] {
        guard !movingMeetingIds.isEmpty else { return [] }
        return try dbQueue.read { db in
            let placeholders = movingMeetingIds.map { _ in "?" }.joined(separator: ",")
            var arguments: StatementArguments = [SummaryExportType.workspace, workspaceId]
            arguments += StatementArguments(movingMeetingIds)
            let records = try SummaryExportRecord.fetchAll(
                db,
                sql: """
                SELECT summary_exports.*
                FROM summary_exports
                JOIN meetings ON meetings.id = summary_exports.meetingId
                WHERE summary_exports.type = ?
                  AND meetings.workspace_id = ?
                  AND summary_exports.meetingId NOT IN (\(placeholders))
                """,
                arguments: arguments
            )
            return records.compactMap(\.workspaceRelativePath)
        }
    }

    package func commitMeetingMove(
        ids: Set<UUID>,
        toProjectId: UUID?,
        workspaceId: UUID,
        workspaceExportUpdates: [MeetingWorkspaceExportUpdate]
    ) throws {
        guard !ids.isEmpty else { return }
        try dbQueue.write { db in
            if let toProjectId {
                guard let destination = try ProjectRecord.fetchOne(db, key: toProjectId),
                      destination.workspaceId == workspaceId
                else {
                    throw ProjectWorkspaceError.invalidMoveDestination
                }
            }

            _ = try MeetingRecord
                .filter(ids.contains(Column("id")))
                .filter(Column("workspace_id") == workspaceId)
                .updateAll(db, Column("projectId").set(to: toProjectId))

            try Self.updateWorkspaceExports(workspaceExportUpdates, forMeetingIds: ids, in: db)
        }
    }

    package func fetchAllProjects(workspaceId: UUID) throws -> [ProjectRecord] {
        try dbQueue.read { db in
            try ProjectRecord.fetchResolvedAll(workspaceId: workspaceId, in: db)
        }
    }

    package func meetingIds(projectHierarchy projectId: UUID, workspaceId: UUID) throws -> Set<UUID> {
        try dbQueue.read { db in
            let projectIds = try ProjectRecord.hierarchy(projectId: projectId, workspaceId: workspaceId, in: db).map(\.id)
            guard !projectIds.isEmpty else { return [] }
            return try UUID.fetchSet(
                db,
                sql: "SELECT id FROM meetings WHERE projectId IN (\(projectIds.map { _ in "?" }.joined(separator: ",")))",
                arguments: StatementArguments(projectIds)
            )
        }
    }

    package func fetchProject(id: UUID) throws -> ProjectRecord? {
        try dbQueue.read { db in
            try ProjectRecord.fetchResolved(id: id, in: db)
        }
    }

    package func createProject(
        workspaceId: UUID,
        parentProjectId: UUID?,
        name: String,
        description: String,
        projectType: ProjectType?,
        appearance: ProjectAppearance? = nil
    ) throws -> ProjectRecord {
        try dbQueue.write { db in
            guard DahliaProjectName.normalizedName(name) == name else {
                throw ProjectWorkspaceError.invalidName
            }
            if let parentProjectId {
                guard let parent = try ProjectRecord.fetchOne(db, key: parentProjectId),
                      parent.workspaceId == workspaceId else {
                    throw ProjectWorkspaceError.projectNotFound
                }
                guard parent.parentProjectId == nil else {
                    throw ProjectWorkspaceError.hierarchyTooDeep
                }
                guard projectType == nil else {
                    throw ProjectWorkspaceError.typeOwnedByRoot
                }
            }
            let record = ProjectRecord(
                id: .v7(),
                workspaceId: workspaceId,
                parentProjectId: parentProjectId,
                name: name,
                createdAt: .now,
                description: description,
                projectType: parentProjectId == nil ? (projectType ?? .undefined) : nil,
                icon: parentProjectId == nil ? appearance?.icon.rawValue : nil,
                color: parentProjectId == nil ? appearance?.color.rawValue : nil
            )
            try record.insert(db)
            return try ProjectRecord.fetchResolved(id: record.id, in: db) ?? record
        }
    }

    package func updateProject(
        id: UUID,
        workspaceId: UUID,
        parentProjectId: UUID?,
        name: String,
        description: String,
        projectType: ProjectType,
        workspaceExportUpdates: [MeetingWorkspaceExportUpdate],
        expectedRevision: Int,
        appearance: ProjectAppearance? = nil
    ) throws -> ProjectRecord {
        try dbQueue.write { db in
            let records = try ProjectRecord.fetchResolvedAll(workspaceId: workspaceId, in: db)
            guard var project = records.first(where: { $0.id == id }) else {
                throw ProjectWorkspaceError.projectNotFound
            }
            guard project.revision == expectedRevision else {
                throw ProjectWorkspaceError.staleRevision(current: project.revision)
            }
            guard DahliaProjectName.normalizedName(name) == name else {
                throw ProjectWorkspaceError.invalidName
            }
            let descendants = Array(ProjectRecord.hierarchy(projectId: id, records: records).dropFirst())
            let descendantIDs = Set(descendants.map(\.id))
            guard parentProjectId != id,
                  parentProjectId.map({ !descendantIDs.contains($0) }) ?? true else {
                throw ProjectWorkspaceError.cycleDetected
            }
            if let parentProjectId {
                guard let parent = records.first(where: { $0.id == parentProjectId }) else {
                    throw ProjectWorkspaceError.projectNotFound
                }
                guard parent.parentProjectId == nil, descendants.isEmpty else {
                    throw ProjectWorkspaceError.hierarchyTooDeep
                }
            }
            let locationChanged = project.parentProjectId != parentProjectId || project.name != name
            let typeChanged = parentProjectId == nil && project.projectType != projectType
            let appearanceChanged = parentProjectId == nil
                && (appearance.map { project.icon != $0.icon.rawValue || project.color != $0.color.rawValue } ?? false)
            let changed = locationChanged || typeChanged || project.description != description || appearanceChanged
            guard changed else { return project }

            project.parentProjectId = parentProjectId
            project.name = name
            project.description = description
            project.projectType = parentProjectId == nil ? projectType : nil
            if parentProjectId == nil, let appearance {
                project.appearance = appearance
            }
            project.revision += 1
            try project.update(db)
            if locationChanged || typeChanged {
                try ProjectRecord.incrementRevisions(descendantIDs, in: db)
            }
            let meetingIds = Set(workspaceExportUpdates.map(\.meetingId))
            try Self.updateWorkspaceExports(
                workspaceExportUpdates,
                forMeetingIds: meetingIds,
                in: db
            )
            guard let resolved = try ProjectRecord.fetchResolved(id: id, in: db) else {
                throw ProjectWorkspaceError.projectNotFound
            }
            return resolved
        }
    }

    package func updateProjectDescription(
        id: UUID,
        workspaceId: UUID,
        description: String,
        expectedRevision: Int? = nil
    ) throws -> Bool {
        try dbQueue.write { db in
            guard var record = try ProjectRecord
                .filter(Column("id") == id && Column("workspace_id") == workspaceId)
                .fetchOne(db) else {
                return false
            }
            if let expectedRevision, record.revision != expectedRevision {
                throw ProjectWorkspaceError.staleRevision(current: record.revision)
            }
            record.description = description
            record.revision += 1
            try record.update(db)
            return true
        }
    }

    package func updateProjectLocation(
        id: UUID,
        workspaceId: UUID,
        parentProjectId: UUID?,
        name: String,
        workspaceExportUpdates: [MeetingWorkspaceExportUpdate],
        expectedRevision: Int? = nil
    ) throws -> ProjectRecord {
        try dbQueue.write { db in
            let records = try ProjectRecord.fetchResolvedAll(workspaceId: workspaceId, in: db)
            guard var project = records.first(where: { $0.id == id }) else {
                throw ProjectWorkspaceError.projectNotFound
            }
            if let expectedRevision, project.revision != expectedRevision {
                throw ProjectWorkspaceError.staleRevision(current: project.revision)
            }
            guard DahliaProjectName.normalizedName(name) == name else {
                throw ProjectWorkspaceError.invalidName
            }
            if let parentProjectId {
                guard parentProjectId != id else {
                    throw ProjectWorkspaceError.cycleDetected
                }
                guard let parent = records.first(where: { $0.id == parentProjectId }) else {
                    throw ProjectWorkspaceError.projectNotFound
                }
                guard parent.parentProjectId == nil,
                      !records.contains(where: { $0.parentProjectId == project.id }) else {
                    throw ProjectWorkspaceError.hierarchyTooDeep
                }
            }
            let effectiveType = ProjectRecord.effectiveType(for: project.id, records: records)?.type ?? .undefined
            let wasRoot = project.parentProjectId == nil
            project.parentProjectId = parentProjectId
            project.name = name
            project.projectType = parentProjectId == nil
                ? (wasRoot ? project.projectType ?? .undefined : effectiveType)
                : nil
            project.revision += 1
            try project.update(db)

            let descendantIds = try Set(
                ProjectRecord.hierarchy(projectId: project.id, workspaceId: workspaceId, in: db)
                    .dropFirst()
                    .map(\.id)
            )
            try ProjectRecord.incrementRevisions(descendantIds, in: db)
            let meetingIds = Set(workspaceExportUpdates.map(\.meetingId))
            try Self.updateWorkspaceExports(
                workspaceExportUpdates,
                forMeetingIds: meetingIds,
                in: db
            )
            guard let resolved = try ProjectRecord.fetchResolved(id: project.id, in: db) else {
                throw ProjectWorkspaceError.projectNotFound
            }
            return resolved
        }
    }

    package func updateRootProjectType(
        id: UUID,
        workspaceId: UUID,
        projectType: ProjectType,
        expectedRevision: Int? = nil
    ) throws -> ProjectRecord {
        try dbQueue.write { db in
            guard var project = try ProjectRecord
                .filter(Column("id") == id && Column("workspace_id") == workspaceId)
                .fetchOne(db) else {
                throw ProjectWorkspaceError.projectNotFound
            }
            if let expectedRevision, project.revision != expectedRevision {
                throw ProjectWorkspaceError.staleRevision(current: project.revision)
            }
            guard project.parentProjectId == nil else {
                throw ProjectWorkspaceError.typeOwnedByRoot
            }
            guard project.projectType != projectType else {
                return try ProjectRecord.fetchResolved(id: id, in: db) ?? project
            }
            project.projectType = projectType
            project.revision += 1
            try project.update(db)
            let descendantIds = try Set(
                ProjectRecord.hierarchy(projectId: id, workspaceId: project.workspaceId, in: db)
                    .dropFirst()
                    .map(\.id)
            )
            try ProjectRecord.incrementRevisions(descendantIds, in: db)
            return try ProjectRecord.fetchResolved(id: id, in: db) ?? project
        }
    }
}

package extension ProjectStore {
    func deleteProjectHierarchy(
        projectId: UUID,
        workspaceId: UUID,
        meetingDisposition: ProjectMeetingDisposition,
        workspaceExportUpdates: [MeetingWorkspaceExportUpdate] = [],
        managedAudioRootURL: URL = BatchAudioStorage.managedRootURL
    ) throws {
        let meetingIds = try meetingIds(projectHierarchy: projectId, workspaceId: workspaceId)
        let audio = meetingDisposition == .deleteMeetings
            ? try RecordingAudioDeletion(meetingIds: meetingIds, database: dbQueue, managedRootURL: managedAudioRootURL)
            : nil
        defer { withExtendedLifetime(audio) {} }
        do {
            try dbQueue.write { db in
                let hierarchy = try ProjectRecord.hierarchy(projectId: projectId, workspaceId: workspaceId, in: db)
                guard !hierarchy.isEmpty else { return }
                let projectIds = Set(hierarchy.map(\.id))

                switch meetingDisposition {
                case let .move(destinationId):
                    guard let destination = try ProjectRecord.fetchOne(db, key: destinationId),
                          destination.workspaceId == workspaceId,
                          !projectIds.contains(destinationId)
                    else {
                        throw ProjectWorkspaceError.invalidMoveDestination
                    }
                    if !meetingIds.isEmpty {
                        _ = try MeetingRecord
                            .filter(meetingIds.contains(Column("id")))
                            .updateAll(db, Column("projectId").set(to: destinationId))
                        try Self.updateWorkspaceExports(workspaceExportUpdates, forMeetingIds: meetingIds, in: db)
                    }
                case .deleteMeetings:
                    break
                }

                if meetingDisposition == .deleteMeetings, !meetingIds.isEmpty {
                    _ = try MeetingRecord.filter(meetingIds.contains(Column("id"))).deleteAll(db)
                }
                for id in hierarchy.reversed().map(\.id) {
                    _ = try ProjectRecord.deleteOne(db, key: id)
                }
            }
        } catch let operationError {
            if let audio {
                try audio.cancel(after: operationError)
            }
            throw operationError
        }
        audio?.discard()
    }
}
