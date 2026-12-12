import DahliaFoundation
import Foundation

package final class ProjectWorkspaceService: Sendable {
    package typealias TrashHandler = @Sendable (URL) throws -> URL

    private struct TrashedSummary {
        let originalURL: URL
        let trashURL: URL
    }

    private let domain: ProjectDomainService
    private let managedAudioRootURL: URL
    private var fileManager: FileManager { .default }
    private let trashHandler: TrashHandler

    package init(
        database: any WriteDatabase,
        workspace: WorkspaceRecord,
        managedAudioRootURL: URL = BatchAudioStorage.managedRootURL,
        trashHandler: @escaping TrashHandler = ProjectWorkspaceService.moveToTrash,
        summaryFileResolver: @escaping ProjectDomainService.SummaryFileResolver = ProjectDomainService.resolveSummaryFile
    ) {
        domain = ProjectDomainService(
            repository: ProjectStore(dbQueue: database),
            workspace: workspace,
            summaryFileResolver: summaryFileResolver
        )
        self.managedAudioRootURL = managedAudioRootURL
        self.trashHandler = trashHandler
    }

    @concurrent
    package static func assignMeetingProject(
        id: UUID, toProjectId: UUID?, database: any WriteDatabase
    ) async throws -> (workspace: WorkspaceRecord, project: ProjectRecord?)? {
        guard let meeting = try MeetingReadStore(database: database).fetchMeeting(id: id),
              let workspace = try WorkspaceStore(database: database).fetchAllWorkspaces().first(where: { $0.id == meeting.workspaceId })
        else { return nil }
        let repository = ProjectStore(dbQueue: database)
        if meeting.projectId != toProjectId {
            try ProjectDomainService(repository: repository, workspace: workspace)
                .moveMeetings(ids: [id], toProjectId: toProjectId)
        }
        return try (workspace, toProjectId.flatMap(repository.fetchProject(id:)))
    }

    @concurrent
    package func createProject(
        name: String,
        parentProjectId: UUID?,
        projectType: ProjectType? = nil,
        description: String = "",
        appearance: ProjectAppearance? = nil
    ) async throws -> ProjectRecord {
        try domain.createProject(
            name: name,
            parentProjectId: parentProjectId,
            projectType: projectType,
            description: description,
            appearance: appearance
        )
    }

    @concurrent
    package func fetchOrCreateRootProject(name: String) async throws -> ProjectRecord {
        try domain.fetchOrCreateRootProject(name: name)
    }

    @concurrent
    package func renameProject(
        id: UUID,
        newName: String,
        expectedRevision: Int? = nil
    ) async throws -> ProjectRecord {
        try domain.renameProject(id: id, newName: newName, expectedRevision: expectedRevision)
    }

    @concurrent
    package func reparentProject(
        id: UUID,
        parentProjectId: UUID?,
        expectedRevision: Int? = nil
    ) async throws -> ProjectRecord {
        try domain.reparentProject(id: id, parentProjectId: parentProjectId, expectedRevision: expectedRevision)
    }

    @concurrent
    package func updateRootProjectType(
        id: UUID,
        projectType: ProjectType,
        expectedRevision: Int? = nil
    ) async throws -> ProjectRecord {
        try domain.updateRootProjectType(id: id, projectType: projectType, expectedRevision: expectedRevision)
    }

    @concurrent
    package func updateProject(
        id: UUID,
        name: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        description: String,
        expectedRevision: Int,
        appearance: ProjectAppearance? = nil
    ) async throws -> ProjectRecord {
        try domain.updateProject(
            id: id,
            name: name,
            parentProjectId: parentProjectId,
            projectType: projectType,
            description: description,
            expectedRevision: expectedRevision,
            appearance: appearance
        )
    }

    @concurrent
    package func updateProjectDescription(
        id: UUID,
        description: String,
        expectedRevision: Int? = nil
    ) async throws -> Bool {
        try domain.updateProjectDescription(id: id, description: description, expectedRevision: expectedRevision)
    }

    @concurrent
    package func moveMeetings(ids: Set<UUID>, toProjectId: UUID?) async throws {
        try domain.moveMeetings(ids: ids, toProjectId: toProjectId)
    }

    @concurrent
    package func deleteProjectHierarchy(
        id: UUID,
        meetingDisposition: ProjectMeetingDisposition,
        deletesSummaryFiles: Bool = false
    ) async throws {
        try domain.withNotifyingMutation {
            try deleteProjectHierarchyUnlocked(
                id: id,
                meetingDisposition: meetingDisposition,
                deletesSummaryFiles: deletesSummaryFiles
            )
        }
    }

    private func deleteProjectHierarchyUnlocked(
        id: UUID,
        meetingDisposition: ProjectMeetingDisposition,
        deletesSummaryFiles: Bool
    ) throws {
        let repository = domain.repository
        let workspace = domain.workspace
        guard let project = try repository.fetchProject(id: id), project.workspaceId == workspace.id else {
            throw ProjectWorkspaceError.projectNotFound
        }

        let movePlan: ProjectDomainService.MeetingMovePlan?
        if case let .move(destinationId) = meetingDisposition {
            let hierarchyIds = try Set(
                ProjectRecord.hierarchy(
                    projectId: id,
                    records: repository.fetchAllProjects(workspaceId: workspace.id)
                ).map(\.id)
            )
            guard let destination = try repository.fetchProject(id: destinationId),
                  destination.workspaceId == workspace.id,
                  !hierarchyIds.contains(destinationId)
            else {
                throw ProjectWorkspaceError.invalidMoveDestination
            }
            let hierarchyMeetingIds = try repository.meetingIds(projectHierarchy: id, workspaceId: workspace.id)
            movePlan = try domain.makeMeetingMovePlan(ids: hierarchyMeetingIds, toProjectId: destinationId)
        } else {
            movePlan = nil
        }

        let trashedSummaries = meetingDisposition == .deleteMeetings && deletesSummaryFiles
            ? try trashTrackedSummaries(projectId: id)
            : []
        let relocations = movePlan?.relocations ?? []
        do {
            try domain.performSummaryRelocations(relocations) {
                try repository.deleteProjectHierarchy(
                    projectId: id,
                    workspaceId: workspace.id,
                    meetingDisposition: meetingDisposition,
                    workspaceExportUpdates: movePlan?.workspaceExportUpdates ?? [],
                    managedAudioRootURL: managedAudioRootURL
                )
            }
        } catch {
            try restoreTrashedSummaries(trashedSummaries)
            throw error
        }
    }

    private func trashTrackedSummaries(projectId: UUID) throws -> [TrashedSummary] {
        let repository = domain.repository
        let workspace = domain.workspace
        guard let workspaceURL = workspace.url else { return [] }
        let meetingIds = try repository.meetingIds(projectHierarchy: projectId, workspaceId: workspace.id)
        guard !meetingIds.isEmpty else { return [] }
        let candidates = try repository.fetchMeetingMoveCandidates(ids: meetingIds, workspaceId: workspace.id)
        let externalPaths = try repository.externalWorkspaceSummaryPaths(
            movingMeetingIds: meetingIds,
            workspaceId: workspace.id
        )
        let externalIdentities = try Set(externalPaths.compactMap {
            try domain.summaryFileResolver($0, workspaceURL).map {
                DahliaWorkspaceFileIdentity.resolve($0, fileManager: fileManager)
            }
        })
        var trashed: [TrashedSummary] = []
        var handled: Set<DahliaWorkspaceFileIdentity> = []
        do {
            for candidate in candidates where candidate.hasWorkspaceExport {
                guard let source = try domain.summaryFileResolver(candidate.workspaceRelativePath, workspaceURL) else { continue }
                guard domain.isInsideWorkspaceAfterResolvingSymlinks(source),
                      domain.pathContainsNoSymlinks(source) else {
                    throw ProjectWorkspaceError.invalidMoveDestination
                }
                let identity = DahliaWorkspaceFileIdentity.resolve(source, fileManager: fileManager)
                guard handled.insert(identity).inserted else { continue }
                guard !externalIdentities.contains(identity) else {
                    throw ProjectWorkspaceError.summaryFileShared(source.lastPathComponent)
                }
                try trashed.append(TrashedSummary(originalURL: source, trashURL: trashHandler(source)))
            }
            return trashed
        } catch {
            try restoreTrashedSummaries(trashed)
            throw error
        }
    }

    private func restoreTrashedSummaries(_ summaries: [TrashedSummary]) throws {
        var firstError: Error?
        for summary in summaries.reversed() {
            do {
                try fileManager.moveItem(at: summary.trashURL, to: summary.originalURL)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw ProjectWorkspaceError.rollbackFailed(
                operation: L10n.projectOperationFailed,
                rollback: firstError.localizedDescription
            )
        }
    }

    private static func moveToTrash(_ url: URL) throws -> URL {
        var trashedURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &trashedURL)
        guard let trashedURL else { throw ProjectWorkspaceError.trashLocationUnavailable }
        return trashedURL as URL
    }
}
