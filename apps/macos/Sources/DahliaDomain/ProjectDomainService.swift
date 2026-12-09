import DahliaFoundation
import DahliaStorage
import Darwin
import Foundation

package struct ProjectDomainService: Sendable {
    package typealias SummaryFileResolver = @Sendable (String?, URL) throws -> URL?

    package struct SummaryRelocation {
        package let sourceURL: URL
        package let destinationURL: URL
    }

    package struct MeetingMovePlan {
        package let meetingIds: Set<UUID>
        package let relocations: [SummaryRelocation]
        package let workspaceExportUpdates: [ProjectStore.MeetingWorkspaceExportUpdate]
    }

    package struct ProjectSummaryMovePlan {
        package let relocations: [SummaryRelocation]
        package let workspaceExportUpdates: [ProjectStore.MeetingWorkspaceExportUpdate]
    }

    let repository: ProjectStore
    let workspace: WorkspaceRecord
    var fileManager: FileManager { .default }
    let summaryFileResolver: SummaryFileResolver

    package init(
        repository: ProjectStore,
        workspace: WorkspaceRecord,
        summaryFileResolver: @escaping SummaryFileResolver = Self.resolveSummaryFile
    ) {
        self.repository = repository
        self.workspace = workspace
        self.summaryFileResolver = summaryFileResolver
    }

    package func createProject(
        name: String,
        parentProjectId: UUID?,
        projectType: ProjectType? = nil,
        description: String = "",
        appearance: ProjectAppearance? = nil
    ) throws -> ProjectRecord {
        try withNotifyingMutation {
            try createProjectUnlocked(
                name: name,
                parentProjectId: parentProjectId,
                projectType: projectType,
                description: description,
                appearance: appearance
            )
        }
    }

    package func fetchOrCreateRootProject(name: String) throws -> ProjectRecord {
        let name = try Self.validatedName(name)
        let (project, changed) = try withMutationLock {
            let projects = try repository.fetchAllProjects(workspaceId: workspace.id)
            if let existing = projects.first(where: {
                $0.parentProjectId == nil
                    && DahliaProjectName.siblingKey($0.name) == DahliaProjectName.siblingKey(name)
            }) {
                return (existing, false)
            }

            let project = try createProjectUnlocked(name: name, parentProjectId: nil)
            return (project, true)
        }
        if changed {
            DahliaWorkspaceChangeNotification.post(workspaceID: workspace.id)
        }
        return project
    }

    package func createProjectUnlocked(
        name: String,
        parentProjectId: UUID?,
        projectType: ProjectType? = nil,
        description: String = "",
        appearance: ProjectAppearance? = nil
    ) throws -> ProjectRecord {
        let name = try Self.validatedName(name)
        let parent = try parentProjectId.map { id in
            guard let project = try repository.fetchProject(id: id), project.workspaceId == workspace.id else {
                throw ProjectWorkspaceError.projectNotFound
            }
            guard project.parentProjectId == nil else {
                throw ProjectWorkspaceError.hierarchyTooDeep
            }
            return project
        }
        if parent != nil, projectType != nil {
            throw ProjectWorkspaceError.typeOwnedByRoot
        }
        return try repository.createProject(
            workspaceId: workspace.id,
            parentProjectId: parentProjectId,
            name: name,
            description: description,
            projectType: projectType,
            appearance: appearance
        )
    }

    package func renameProject(
        id: UUID,
        newName: String,
        expectedRevision: Int? = nil
    ) throws -> ProjectRecord {
        try withNotifyingMutation {
            try renameProjectUnlocked(
                id: id,
                newName: newName,
                expectedRevision: expectedRevision
            )
        }
    }

    package func renameProjectUnlocked(
        id: UUID,
        newName: String,
        expectedRevision: Int?
    ) throws -> ProjectRecord {
        guard let project = try repository.fetchProject(id: id), project.workspaceId == workspace.id else {
            throw ProjectWorkspaceError.projectNotFound
        }
        if let expectedRevision, project.revision != expectedRevision {
            throw ProjectWorkspaceError.staleRevision(current: project.revision)
        }
        let newName = try Self.validatedName(newName)
        guard newName != project.name else { return project }

        let parentPath = project.path.split(separator: "/").dropLast().joined(separator: "/")
        let newPath = parentPath.isEmpty ? newName : "\(parentPath)/\(newName)"
        let summaryPlan = try projectSummaryMovePlan(
            projectId: id,
            oldPrefix: project.path,
            newPrefix: newPath
        )
        var renamed: ProjectRecord?
        try performSummaryRelocations(summaryPlan.relocations) {
            renamed = try repository.updateProjectLocation(
                id: id,
                workspaceId: workspace.id,
                parentProjectId: project.parentProjectId,
                name: newName,
                workspaceExportUpdates: summaryPlan.workspaceExportUpdates,
                expectedRevision: expectedRevision
            )
        }
        guard let renamed else { throw ProjectWorkspaceError.projectNotFound }
        return renamed
    }

    package func reparentProject(
        id: UUID,
        parentProjectId: UUID?,
        expectedRevision: Int? = nil
    ) throws -> ProjectRecord {
        try withNotifyingMutation {
            try reparentProjectUnlocked(
                id: id,
                parentProjectId: parentProjectId,
                expectedRevision: expectedRevision
            )
        }
    }

    package func reparentProjectUnlocked(
        id: UUID,
        parentProjectId: UUID?,
        expectedRevision: Int?
    ) throws -> ProjectRecord {
        guard let project = try repository.fetchProject(id: id), project.workspaceId == workspace.id else {
            throw ProjectWorkspaceError.projectNotFound
        }
        if let expectedRevision, project.revision != expectedRevision {
            throw ProjectWorkspaceError.staleRevision(current: project.revision)
        }
        guard project.parentProjectId != parentProjectId else { return project }

        let projects = try repository.fetchAllProjects(workspaceId: workspace.id)
        let descendantIds = Set(ProjectRecord.hierarchy(projectId: id, records: projects).dropFirst().map(\.id))
        guard parentProjectId != id,
              parentProjectId.map({ !descendantIds.contains($0) }) ?? true else {
            throw ProjectWorkspaceError.cycleDetected
        }

        let parent = try parentProjectId.map { parentId in
            guard let parent = projects.first(where: { $0.id == parentId }),
                  parent.workspaceId == workspace.id else {
                throw ProjectWorkspaceError.projectNotFound
            }
            guard parent.parentProjectId == nil else {
                throw ProjectWorkspaceError.hierarchyTooDeep
            }
            return parent
        }
        if parent != nil, !descendantIds.isEmpty {
            throw ProjectWorkspaceError.hierarchyTooDeep
        }
        let newPath = parent.map { "\($0.path)/\(project.name)" } ?? project.name
        let summaryPlan = try projectSummaryMovePlan(
            projectId: id,
            oldPrefix: project.path,
            newPrefix: newPath
        )
        var moved: ProjectRecord?
        try performSummaryRelocations(summaryPlan.relocations) {
            moved = try repository.updateProjectLocation(
                id: id,
                workspaceId: workspace.id,
                parentProjectId: parentProjectId,
                name: project.name,
                workspaceExportUpdates: summaryPlan.workspaceExportUpdates,
                expectedRevision: expectedRevision
            )
        }
        guard let moved else { throw ProjectWorkspaceError.projectNotFound }
        return moved
    }

    package func updateRootProjectType(
        id: UUID,
        projectType: ProjectType,
        expectedRevision: Int? = nil
    ) throws -> ProjectRecord {
        try withNotifyingMutation {
            guard let project = try repository.fetchProject(id: id), project.workspaceId == workspace.id else {
                throw ProjectWorkspaceError.projectNotFound
            }
            return try repository.updateRootProjectType(
                id: id,
                workspaceId: workspace.id,
                projectType: projectType,
                expectedRevision: expectedRevision
            )
        }
    }

    package func updateProject(
        id: UUID,
        name: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        description: String,
        expectedRevision: Int,
        appearance: ProjectAppearance? = nil
    ) throws -> ProjectRecord {
        try withNotifyingMutation {
            try updateProjectUnlocked(
                id: id, name: name, parentProjectId: parentProjectId,
                projectType: projectType, description: description,
                expectedRevision: expectedRevision, appearance: appearance
            )
        }
    }

    package func updateProjectUnlocked(
        id: UUID,
        name: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        description: String,
        expectedRevision: Int,
        appearance: ProjectAppearance? = nil
    ) throws -> ProjectRecord {
        guard let project = try repository.fetchProject(id: id), project.workspaceId == workspace.id else {
            throw ProjectWorkspaceError.projectNotFound
        }
        guard project.revision == expectedRevision else {
            throw ProjectWorkspaceError.staleRevision(current: project.revision)
        }
        let name = try Self.validatedName(name)
        let projects = try repository.fetchAllProjects(workspaceId: workspace.id)
        let descendants = Array(ProjectRecord.hierarchy(projectId: id, records: projects).dropFirst())
        let descendantIDs = Set(descendants.map(\.id))
        guard parentProjectId != id,
              parentProjectId.map({ !descendantIDs.contains($0) }) ?? true else {
            throw ProjectWorkspaceError.cycleDetected
        }
        let parent = try parentProjectId.map { parentID in
            guard let parent = projects.first(where: { $0.id == parentID }) else {
                throw ProjectWorkspaceError.projectNotFound
            }
            guard parent.parentProjectId == nil, descendants.isEmpty else {
                throw ProjectWorkspaceError.hierarchyTooDeep
            }
            return parent
        }
        let newPath = parent.map { "\($0.path)/\(name)" } ?? name
        let summaryPlan = if project.path == newPath {
            ProjectSummaryMovePlan(relocations: [], workspaceExportUpdates: [])
        } else {
            try projectSummaryMovePlan(
                projectId: id,
                oldPrefix: project.path,
                newPrefix: newPath
            )
        }
        return try performSummaryRelocations(summaryPlan.relocations) {
            try repository.updateProject(
                id: id,
                workspaceId: workspace.id,
                parentProjectId: parentProjectId,
                name: name,
                description: description,
                projectType: projectType,
                workspaceExportUpdates: summaryPlan.workspaceExportUpdates,
                expectedRevision: expectedRevision,
                appearance: appearance
            )
        }
    }

    package func updateProjectDescription(
        id: UUID,
        description: String,
        expectedRevision: Int? = nil
    ) throws -> Bool {
        let changed = try withMutationLock {
            guard let project = try repository.fetchProject(id: id), project.workspaceId == workspace.id else {
                throw ProjectWorkspaceError.projectNotFound
            }
            if let expectedRevision, project.revision != expectedRevision {
                throw ProjectWorkspaceError.staleRevision(current: project.revision)
            }
            return try repository.updateProjectDescription(
                id: id,
                workspaceId: workspace.id,
                description: description,
                expectedRevision: expectedRevision
            )
        }
        if changed {
            DahliaWorkspaceChangeNotification.post(workspaceID: workspace.id)
        }
        return changed
    }

    package func moveMeeting(id: UUID, toProjectId: UUID?) throws {
        try moveMeetings(ids: [id], toProjectId: toProjectId)
    }

    package func moveMeetings(ids: Set<UUID>, toProjectId: UUID?) throws {
        let changed = try withMutationLock {
            try moveMeetingsUnlocked(ids: ids, toProjectId: toProjectId)
        }
        if changed {
            DahliaWorkspaceChangeNotification.post(workspaceID: workspace.id)
        }
    }

    package func moveMeetingsUnlocked(ids: Set<UUID>, toProjectId: UUID?) throws -> Bool {
        let plan = try makeMeetingMovePlan(ids: ids, toProjectId: toProjectId)
        guard !plan.meetingIds.isEmpty else { return false }

        try performSummaryRelocations(plan.relocations) {
            try repository.commitMeetingMove(
                ids: plan.meetingIds,
                toProjectId: toProjectId,
                workspaceId: workspace.id,
                workspaceExportUpdates: plan.workspaceExportUpdates
            )
        }
        return true
    }

    package static func validatedName(_ name: String) throws -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.utf8.count <= 255 else { throw ProjectWorkspaceError.nameTooLong }
        guard DahliaProjectName.normalizedName(name) == name else {
            throw ProjectWorkspaceError.invalidName
        }
        return name
    }
}

package extension ProjectDomainService {
    func withNotifyingMutation<T>(_ operation: () throws -> T) throws -> T {
        let result = try withMutationLock(operation)
        DahliaWorkspaceChangeNotification.post(workspaceID: workspace.id)
        return result
    }

    func withMutationLock<T>(_ operation: () throws -> T) throws -> T {
        guard let workspaceURL = workspace.url else { return try operation() }
        do {
            return try DahliaWorkspaceMutationLock.withLock(
                workspaceURL: workspaceURL,
                workspaceID: workspace.id,
                operation: operation
            )
        } catch is DahliaWorkspaceMutationLockError {
            throw ProjectWorkspaceError.workspaceBusy
        }
    }

    func projectURL(path: String) throws -> URL {
        guard let workspaceURL = workspace.url else { throw ProjectWorkspaceError.invalidMoveDestination }
        return workspaceURL.appending(path: path, directoryHint: .isDirectory)
    }

    func performSummaryRelocations<Result>(
        _ relocations: [SummaryRelocation],
        operation: () throws -> Result
    ) throws -> Result {
        guard !relocations.isEmpty else { return try operation() }
        guard let workspaceURL = workspace.url else { throw ProjectWorkspaceError.invalidMoveDestination }
        let createdDirectories = try createOutputDirectories(for: relocations)
        var completed: [SummaryRelocation] = []
        do {
            for relocation in relocations {
                try DahliaWorkspaceFileMover.moveItem(
                    at: relocation.sourceURL,
                    to: relocation.destinationURL,
                    inside: workspaceURL
                )
                completed.append(relocation)
            }
            return try operation()
        } catch let operationError {
            var rollbackError: (any Error)?
            for relocation in completed.reversed() {
                do {
                    try DahliaWorkspaceFileMover.moveItem(
                        at: relocation.destinationURL,
                        to: relocation.sourceURL,
                        inside: workspaceURL
                    )
                } catch {
                    rollbackError = rollbackError ?? error
                }
            }
            for directory in createdDirectories.reversed() {
                do {
                    try removeNewEmptyDirectory(directory)
                } catch {
                    rollbackError = rollbackError ?? error
                }
            }
            if let rollbackError {
                throw ProjectWorkspaceError.rollbackFailed(
                    operation: operationError.localizedDescription,
                    rollback: rollbackError.localizedDescription
                )
            }
            throw operationError
        }
    }

    func createOutputDirectories(for relocations: [SummaryRelocation]) throws -> [URL] {
        guard !relocations.isEmpty else { return [] }
        guard let workspaceURL = workspace.url else { throw ProjectWorkspaceError.invalidMoveDestination }
        let fileManager = FileManager.default
        let directories = Set(relocations.map { $0.destinationURL.deletingLastPathComponent().standardizedFileURL })
            .sorted { $0.pathComponents.count < $1.pathComponents.count }
        var created: [URL] = []
        do {
            for directory in directories {
                try validateOutputDirectory(directory)
                let root = workspaceURL.standardizedFileURL
                var current = root
                for component in directory.pathComponents.dropFirst(root.pathComponents.count) {
                    current.append(path: component, directoryHint: .isDirectory)
                    guard !fileManager.fileExists(atPath: current.path) else { continue }
                    try fileManager.createDirectory(at: current, withIntermediateDirectories: false)
                    created.append(current)
                }
            }
            return created
        } catch let operationError {
            var rollbackError: (any Error)?
            for directory in created.reversed() {
                do {
                    try removeNewEmptyDirectory(directory)
                } catch {
                    rollbackError = rollbackError ?? error
                }
            }
            if let rollbackError {
                throw ProjectWorkspaceError.rollbackFailed(
                    operation: operationError.localizedDescription,
                    rollback: rollbackError.localizedDescription
                )
            }
            throw operationError
        }
    }

    func removeNewEmptyDirectory(_ url: URL) throws {
        let result: Int32 = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return Darwin.rmdir(path)
        }
        guard result == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

}
