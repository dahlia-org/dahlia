import DahliaFoundation
import DahliaStorage
import Darwin
import Foundation
import GRDB

public extension MeetingAccessStore {
    func queryProjects(_ query: ProjectQuery = ProjectQuery()) throws -> ProjectQueryResult {
        try readAccess.read { db in
            let workspace = try workspaceWorkspace(in: db)
            let projects = try projectMetadata(in: db)
            let normalizedQuery = query.query?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ProjectQueryResult(
                workspace: workspace.scoped,
                projects: projects.filter { project in
                    if let projectID = query.projectID, project.projectID != projectID { return false }
                    if let type = query.type, project.effectiveType != type { return false }
                    guard let normalizedQuery, !normalizedQuery.isEmpty else { return true }
                    return project.name.localizedCaseInsensitiveContains(normalizedQuery)
                        || project.path.localizedCaseInsensitiveContains(normalizedQuery)
                        || project.description.localizedCaseInsensitiveContains(normalizedQuery)
                }
            )
        }
    }

    func createProject(
        name: String,
        parentProjectID: UUID?,
        projectType: ProjectWorkspaceType?,
        description: String = ""
    ) throws -> ProjectMutationResult {
        try requireWriteAccess()
        return try withProjectDomainErrors {
            let domain = try projectDomainService()
            let project = try domain.createProject(
                name: name, parentProjectId: parentProjectID,
                projectType: projectType.flatMap { ProjectType(rawValue: $0.rawValue) },
                description: description
            )
            return try ProjectMutationResult(
                project: requiredProjectMetadata(id: project.id), changed: true,
                affectedProjectIDs: [project.id], effectiveTypeChangedProjectIDs: []
            )
        }
    }

    func updateProject(id: UUID, update: ProjectUpdate) throws -> ProjectMutationResult {
        try requireWriteAccess()
        let workspace = try readAccess.read(workspaceWorkspace(in:))
        var committed = false

        do {
            let result = try withWorkspaceMutationLock(workspaceURL: workspace.url) {
                let beforeRows = try readAccess.read(projectRows(in:))
                let plan = try makeProjectUpdatePlan(id: id, update: update, rows: beforeRows)
                guard plan.changed else {
                    return try ProjectMutationResult(
                        project: requiredProjectMetadata(id: id),
                        changed: false,
                        affectedProjectIDs: [],
                        effectiveTypeChangedProjectIDs: []
                    )
                }
                try withProjectDomainErrors {
                    _ = try projectDomainService().updateProjectUnlocked(
                        id: id, name: plan.name, parentProjectId: plan.parentProjectID,
                        projectType: plan.explicitType.flatMap { ProjectType(rawValue: $0.rawValue) } ?? .undefined,
                        description: plan.description, expectedRevision: update.expectedRevision
                    )
                }

                committed = true
                let afterRows = try readAccess.read(projectRows(in:))
                let afterTypes = effectiveProjectTypes(afterRows)
                let effectiveTypeChanged = plan.hierarchyIDs.filter {
                    plan.effectiveTypesBefore[$0]?.type != afterTypes[$0]?.type
                }
                return try ProjectMutationResult(
                    project: requiredProjectMetadata(id: id),
                    changed: true,
                    affectedProjectIDs: (plan.pathChanged || plan.typeChanged ? plan.hierarchyIDs : [id])
                        .sorted(by: uuidSort),
                    effectiveTypeChangedProjectIDs: effectiveTypeChanged.sorted(by: uuidSort)
                )
            }
            if result.changed { DahliaWorkspaceChangeNotification.post(workspaceID: workspaceID) }
            return result
        } catch {
            if committed {
                DahliaWorkspaceChangeNotification.post(workspaceID: workspaceID)
            }
            throw error
        }
    }

    func setMeetingProjectMemberships(
        _ expectations: [MeetingProjectMembershipExpectation],
        projectID: UUID?
    ) throws -> MeetingProjectMembershipResult {
        try requireWriteAccess()
        guard !expectations.isEmpty else {
            return MeetingProjectMembershipResult(changed: false, changedMeetingIDs: [], projectID: projectID)
        }
        guard Set(expectations.map(\.meetingID)).count == expectations.count else {
            throw MeetingAccessError.meetingMembershipConflict
        }
        let workspace = try readAccess.read(workspaceWorkspace(in:))

        let result = try withWorkspaceMutationLock(workspaceURL: workspace.url) {
            _ = try membershipDestinationProjectPath(projectID: projectID)
            let changedIDs = try readAccess.read { db in
                try changedMeetingIDs(
                    expectations: expectations,
                    destinationProjectID: projectID,
                    in: db
                )
            }
            guard !changedIDs.isEmpty else {
                return MeetingProjectMembershipResult(changed: false, changedMeetingIDs: [], projectID: projectID)
            }

            try withProjectDomainErrors {
                let domain = try projectDomainService()
                let plan = try domain.makeMeetingMovePlan(ids: Set(changedIDs), toProjectId: projectID)
                try domain.performSummaryRelocations(plan.relocations) {
                    try commitMeetingMemberships(
                        expectations: expectations, projectID: projectID,
                        meetingIDs: changedIDs, summaryUpdates: plan.workspaceExportUpdates
                    )
                }
            }
            return MeetingProjectMembershipResult(
                changed: true,
                changedMeetingIDs: changedIDs.sorted(by: uuidSort),
                projectID: projectID
            )
        }
        if result.changed {
            DahliaWorkspaceChangeNotification.post(workspaceID: workspaceID)
        }
        return result
    }
}

private extension MeetingAccessStore {
    struct WorkspaceWorkspace {
        let id: UUID
        let name: String
        let path: String?

        var url: URL? { path.map { URL(fileURLWithPath: $0, isDirectory: true) } }
        var scoped: ScopedWorkspace { ScopedWorkspace(id: id, name: name) }
    }

    struct WorkspaceProjectRow {
        let id: UUID
        let parentProjectID: UUID?
        let name: String
        let description: String
        let projectType: ProjectWorkspaceType?
        let revision: Int
    }

    struct EffectiveProjectType {
        let type: ProjectWorkspaceType
        let ownerProjectID: UUID
    }

    struct ProjectUpdatePlan {
        let parentProjectID: UUID?
        let name: String
        let description: String
        let explicitType: ProjectWorkspaceType?
        let oldPath: String
        let newPath: String
        let previousExplicitType: ProjectWorkspaceType?
        let hierarchyIDs: Set<UUID>
        let effectiveTypesBefore: [UUID: EffectiveProjectType]

        var pathChanged: Bool { oldPath != newPath }
        var typeChanged: Bool { previousExplicitType != explicitType }
        let descriptionChanged: Bool

        var changed: Bool {
            pathChanged || typeChanged || descriptionChanged
        }
    }

    func workspaceWorkspace(in db: Database) throws -> WorkspaceWorkspace {
        if accountScope != nil { _ = try fetchWorkspace(in: db) }
        let columns = try Set(String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('projects')"))
        guard columns.isSuperset(of: ["parentProjectId", "name", "nameKey", "projectType", "revision"]) else {
            throw MeetingAccessError.databaseUpgradeRequired
        }
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT id, name, path FROM workspaces WHERE id = ?",
            arguments: [workspaceID]
        ) else {
            throw MeetingAccessError.workspaceNotFound
        }
        return WorkspaceWorkspace(id: row["id"], name: row["name"], path: row["path"])
    }

    func projectRows(in db: Database) throws -> [WorkspaceProjectRow] {
        try Row.fetchAll(
            db,
            sql: """
            SELECT id, parentProjectId, name, description, projectType, revision
            FROM projects
            WHERE workspace_id = ?
            """,
            arguments: [workspaceID]
        ).map { row in
            let rawType: String? = row["projectType"]
            return WorkspaceProjectRow(
                id: row["id"],
                parentProjectID: row["parentProjectId"],
                name: row["name"],
                description: row["description"],
                projectType: rawType.flatMap(ProjectWorkspaceType.init(rawValue:)),
                revision: row["revision"]
            )
        }
    }

    func resolvedProjectPaths(_ rows: [WorkspaceProjectRow]) -> [UUID: String] {
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        var result: [UUID: String] = [:]

        func path(for row: WorkspaceProjectRow, visiting: Set<UUID>) -> String {
            if let path = result[row.id] { return path }
            guard let parentID = row.parentProjectID,
                  let parent = byID[parentID],
                  !visiting.contains(parentID) else {
                result[row.id] = row.name
                return row.name
            }
            let value = "\(path(for: parent, visiting: visiting.union([row.id])))/\(row.name)"
            result[row.id] = value
            return value
        }
        for row in rows {
            _ = path(for: row, visiting: [])
        }
        return result
    }

    func effectiveProjectTypes(
        _ rows: [WorkspaceProjectRow]
    ) -> [UUID: EffectiveProjectType] {
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        var result: [UUID: EffectiveProjectType] = [:]

        func resolve(_ row: WorkspaceProjectRow, visiting: Set<UUID>) -> EffectiveProjectType? {
            if let effective = result[row.id] { return effective }
            guard !visiting.contains(row.id) else { return nil }
            let effective: EffectiveProjectType? = if let parentID = row.parentProjectID, let parent = byID[parentID] {
                resolve(parent, visiting: visiting.union([row.id]))
            } else {
                EffectiveProjectType(
                    type: row.projectType ?? .undefined,
                    ownerProjectID: row.id
                )
            }
            result[row.id] = effective
            return effective
        }

        for row in rows {
            _ = resolve(row, visiting: [])
        }
        return result
    }

    func makeProjectUpdatePlan(
        id: UUID,
        update: ProjectUpdate,
        rows: [WorkspaceProjectRow]
    ) throws -> ProjectUpdatePlan {
        guard let project = rows.first(where: { $0.id == id }) else {
            throw MeetingAccessError.projectNotFound
        }
        guard project.revision == update.expectedRevision else {
            throw MeetingAccessError.projectConflict(
                "expected revision \(update.expectedRevision), current revision \(project.revision)"
            )
        }

        let paths = resolvedProjectPaths(rows)
        let effectiveTypes = effectiveProjectTypes(rows)
        let hierarchyIDs = projectHierarchyIDs(rootID: id, rows: rows)
        let name = try update.name.map(validatedName) ?? project.name
        let parentProjectID: UUID? = switch update.parent {
        case .unchanged: project.parentProjectID
        case .workspaceRoot: nil
        case let .project(parentID): parentID
        }

        guard parentProjectID != id,
              parentProjectID.map({ !hierarchyIDs.contains($0) }) ?? true else {
            throw MeetingAccessError.projectConflict("a project cannot be parented to itself or its descendant")
        }
        let parent = parentProjectID.flatMap { parentID in rows.first(where: { $0.id == parentID }) }
        if parentProjectID != nil, parent == nil {
            throw MeetingAccessError.projectNotFound
        }
        if let parent, parent.parentProjectID != nil {
            throw MeetingAccessError.projectHierarchyTooDeep
        }
        if parentProjectID != nil, hierarchyIDs.count > 1 {
            throw MeetingAccessError.projectHierarchyTooDeep
        }
        if update.projectType != nil,
           project.parentProjectID != nil || parentProjectID != nil {
            throw MeetingAccessError.projectTypeOwnedByRoot
        }

        let oldPath = paths[id] ?? project.name
        let parentPath = parentProjectID.flatMap { paths[$0] }
        let newPath = parentPath.map { "\($0)/\(name)" } ?? name
        let explicitType = resolvedExplicitType(
            update: update,
            project: project,
            parentProjectID: parentProjectID,
            effectiveType: effectiveTypes[id]?.type ?? .undefined
        )
        let description = update.description ?? project.description
        return ProjectUpdatePlan(
            parentProjectID: parentProjectID,
            name: name,
            description: description,
            explicitType: explicitType,
            oldPath: oldPath,
            newPath: newPath,
            previousExplicitType: project.projectType,
            hierarchyIDs: hierarchyIDs,
            effectiveTypesBefore: effectiveTypes,
            descriptionChanged: project.description != description
        )
    }

    func resolvedExplicitType(
        update: ProjectUpdate,
        project: WorkspaceProjectRow,
        parentProjectID: UUID?,
        effectiveType: ProjectWorkspaceType
    ) -> ProjectWorkspaceType? {
        guard parentProjectID == nil else { return nil }
        if let projectType = update.projectType {
            return projectType
        }
        if project.parentProjectID == nil {
            return project.projectType ?? .undefined
        }
        return effectiveType
    }

    func projectHierarchyIDs(rootID: UUID, rows: [WorkspaceProjectRow]) -> Set<UUID> {
        let children = Dictionary(grouping: rows, by: \.parentProjectID)
        var result: Set<UUID> = []
        func append(_ id: UUID) {
            guard result.insert(id).inserted else { return }
            for child in children[id, default: []] {
                append(child.id)
            }
        }
        append(rootID)
        return result
    }

    func projectMetadata(in db: Database) throws -> [ProjectMetadata] {
        let rows = try projectRows(in: db)
        let paths = resolvedProjectPaths(rows)
        let effectiveTypes = effectiveProjectTypes(rows)
        let directCounts = try Dictionary(
            uniqueKeysWithValues: Row.fetchAll(
                db,
                sql: """
                SELECT projectId, COUNT(*) AS count
                FROM meetings
                WHERE workspace_id = ? AND projectId IS NOT NULL
                GROUP BY projectId
                """,
                arguments: [workspaceID]
            ).map { row -> (UUID, Int) in (row["projectId"], row["count"]) }
        )
        let children = Dictionary(grouping: rows, by: \.parentProjectID)
        var descendantCounts: [UUID: Int] = [:]
        func descendantCount(_ id: UUID) -> Int {
            if let count = descendantCounts[id] { return count }
            let count = directCounts[id, default: 0]
                + children[id, default: []].reduce(0) { $0 + descendantCount($1.id) }
            descendantCounts[id] = count
            return count
        }
        return rows.map { row in
            let effective = effectiveTypes[row.id] ?? EffectiveProjectType(
                type: .undefined,
                ownerProjectID: row.id
            )
            return ProjectMetadata(
                projectID: row.id,
                name: row.name,
                path: paths[row.id] ?? row.name,
                parentProjectID: row.parentProjectID,
                rootProjectID: effective.ownerProjectID,
                explicitType: row.projectType,
                effectiveType: effective.type,
                typeOwnerProjectID: effective.ownerProjectID,
                isTypeInherited: row.parentProjectID != nil,
                directMeetingCount: directCounts[row.id, default: 0],
                descendantMeetingCount: descendantCount(row.id),
                description: row.description,
                revision: row.revision
            )
        }.sorted {
            let order = $0.path.localizedStandardCompare($1.path)
            return order == .orderedSame ? uuidSort($0.projectID, $1.projectID) : order == .orderedAscending
        }
    }

    func requiredProjectMetadata(id: UUID) throws -> ProjectMetadata {
        try readAccess.read { db in
            guard let project = try projectMetadata(in: db).first(where: { $0.projectID == id }) else {
                throw MeetingAccessError.projectNotFound
            }
            return project
        }
    }

    func validatedName(_ value: String) throws -> String {
        guard let value = DahliaProjectName.normalizedName(value) else {
            throw MeetingAccessError.invalidProjectName
        }
        return value
    }

    func membershipDestinationProjectPath(projectID: UUID?) throws -> String? {
        try readAccess.read { db in
            let rows = try projectRows(in: db)
            guard let projectID else { return nil }
            guard rows.contains(where: { $0.id == projectID }) else {
                throw MeetingAccessError.projectNotFound
            }
            return resolvedProjectPaths(rows)[projectID]
        }
    }

    func changedMeetingIDs(
        expectations: [MeetingProjectMembershipExpectation],
        destinationProjectID: UUID?,
        in db: Database
    ) throws -> [UUID] {
        let meetingIDs = expectations.map(\.meetingID)
        let placeholders = meetingIDs.map { _ in "?" }.joined(separator: ",")
        var arguments: StatementArguments = [workspaceID]
        arguments += StatementArguments(meetingIDs)
        let rows = try Row.fetchAll(
            db,
            sql: """
            SELECT id, projectId
            FROM meetings
            WHERE workspace_id = ? AND id IN (\(placeholders))
            """,
            arguments: arguments
        )
        let currentProjects = Dictionary(uniqueKeysWithValues: rows.map { row -> (UUID, UUID?) in
            (row["id"], row["projectId"])
        })
        guard currentProjects.count == expectations.count else {
            throw MeetingAccessError.meetingMembershipConflict
        }

        var changedIDs: [UUID] = []
        for expectation in expectations {
            guard let currentValue = currentProjects[expectation.meetingID] else {
                throw MeetingAccessError.meetingMembershipConflict
            }
            guard currentValue == expectation.expectedProjectID else {
                throw MeetingAccessError.meetingMembershipConflict
            }
            if currentValue != destinationProjectID {
                changedIDs.append(expectation.meetingID)
            }
        }
        return changedIDs
    }

    func commitMeetingMemberships(
        expectations: [MeetingProjectMembershipExpectation],
        projectID: UUID?,
        meetingIDs: [UUID],
        summaryUpdates: [ProjectStore.MeetingWorkspaceExportUpdate]
    ) throws {
        try writeAccess.write { db in
            if accountScope != nil { _ = try fetchWorkspace(in: db) }
            _ = try changedMeetingIDs(
                expectations: expectations,
                destinationProjectID: projectID,
                in: db
            )
            for meetingID in meetingIDs {
                try db.execute(
                    sql: "UPDATE meetings SET projectId = ?, updatedAt = ? WHERE id = ? AND workspace_id = ?",
                    arguments: [projectID, Date.now, meetingID, workspaceID]
                )
            }
            try ProjectStore.updateWorkspaceExports(summaryUpdates, forMeetingIds: Set(meetingIDs), in: db)
        }
    }

    func uuidSort(_ lhs: UUID, _ rhs: UUID) -> Bool {
        lhs.uuidString < rhs.uuidString
    }

}

private extension MeetingAccessStore {
    func projectDomainService() throws -> ProjectDomainService {
        let workspace = try readAccess.read { db in
            _ = try fetchWorkspace(in: db)
            guard let workspace = try WorkspaceRecord.fetchOne(db, key: workspaceID) else {
                throw MeetingAccessError.workspaceNotFound
            }
            return workspace
        }
        return ProjectDomainService(repository: projectStore, workspace: workspace)
    }

    func withProjectDomainErrors<Value>(_ operation: () throws -> Value) throws -> Value {
        do {
            return try operation()
        } catch let error as ProjectWorkspaceError {
            switch error {
            case .projectNotFound: throw MeetingAccessError.projectNotFound
            case .invalidName, .nameTooLong: throw MeetingAccessError.invalidProjectName
            case .typeOwnedByRoot: throw MeetingAccessError.projectTypeOwnedByRoot
            case .hierarchyTooDeep: throw MeetingAccessError.projectHierarchyTooDeep
            case .workspaceBusy: throw MeetingAccessError.workspaceBusy
            case .rollbackFailed: throw MeetingAccessError.workspaceRollbackFailed
            case let .projectAlreadyExists(name): throw MeetingAccessError.projectAlreadyExists(name)
            case let .staleRevision(current):
                throw MeetingAccessError.projectConflict("current revision \(current)")
            case .cycleDetected:
                throw MeetingAccessError.projectConflict("a project cannot be parented to itself or its descendant")
            case let .summaryFileAlreadyExists(path), let .summaryFileShared(path), let .summaryFileOutsideWorkspace(path):
                throw MeetingAccessError.projectFileConflict(path)
            case .invalidMoveDestination, .invalidSummaryOutputDestination, .trashLocationUnavailable, .descriptionTooLong:
                throw MeetingAccessError.projectFileConflict(error.localizedDescription)
            }
        }
    }
}
