import DahliaFoundation
import Darwin
import Foundation

package final class ProjectWorkspaceService: Sendable {
    package typealias TrashHandler = @Sendable (URL) throws -> URL
    package typealias SummaryFileResolver = @Sendable (String?, URL) throws -> URL?
    package typealias StagedAudioRestorer = @Sendable ([BatchAudioCleanupService.StagedFile]) throws -> Void

    private struct TrashedSummary {
        package let originalURL: URL
        package let trashURL: URL

        package init(originalURL: URL, trashURL: URL) {
            self.originalURL = originalURL
            self.trashURL = trashURL
        }
    }

    private nonisolated let domain: ProjectDomainService
    private nonisolated let repository: ProjectStore
    private nonisolated let operations: ProjectOperationsStore
    private nonisolated let workspace: WorkspaceRecord
    private let managedAudioRootURL: URL
    private var fileManager: FileManager { .default }
    private let trashHandler: TrashHandler
    private nonisolated let summaryFileResolver: SummaryFileResolver
    private let stagedAudioRestorer: StagedAudioRestorer

    package init(
        database: any WriteDatabase,
        workspace: WorkspaceRecord,
        managedAudioRootURL: URL = BatchAudioStorage.managedRootURL,
        trashHandler: @escaping TrashHandler = ProjectWorkspaceService.moveToTrash,
        summaryFileResolver: @escaping SummaryFileResolver = ProjectDomainService.resolveSummaryFile,
        stagedAudioRestorer: @escaping StagedAudioRestorer = BatchAudioCleanupService.restoreStagedFiles
    ) {
        domain = ProjectDomainService(
            repository: ProjectStore(dbQueue: database),
            workspace: workspace,
            summaryFileResolver: summaryFileResolver
        )
        repository = ProjectStore(dbQueue: database)
        operations = ProjectOperationsStore(dbQueue: database)
        self.workspace = workspace
        self.managedAudioRootURL = managedAudioRootURL
        self.trashHandler = trashHandler
        self.summaryFileResolver = summaryFileResolver
        self.stagedAudioRestorer = stagedAudioRestorer
    }

    @concurrent
    package static func assignMeetingProject(
        id: UUID, toProjectId: UUID?, database: any WriteDatabase
    ) async throws -> (workspace: WorkspaceRecord, project: ProjectRecord?)? {
        guard let meeting = try MeetingReadStore(database: database).fetchMeeting(id: id),
              let workspace = try WorkspaceStore(database: database).fetchAllWorkspaces().first(where: { $0.id == meeting.workspaceId })
        else { return nil }
        if meeting.projectId != toProjectId {
            try ProjectDomainService(repository: ProjectStore(dbQueue: database), workspace: workspace)
                .moveMeeting(id: id, toProjectId: toProjectId)
        }
        return try (workspace, toProjectId.flatMap(ProjectStore(dbQueue: database).fetchProject(id:)))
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

    package nonisolated func updateProject(
        id: UUID,
        name: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        description: String,
        expectedRevision: Int,
        appearance: ProjectAppearance? = nil
    ) throws -> ProjectRecord {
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
    package nonisolated func updateProjectAsync(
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
    package func moveMeeting(id: UUID, toProjectId: UUID?) async throws {
        try domain.moveMeeting(id: id, toProjectId: toProjectId)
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
        let stagedAudio = try withMutationLock {
            try deleteProjectHierarchyUnlocked(
                id: id,
                meetingDisposition: meetingDisposition,
                deletesSummaryFiles: deletesSummaryFiles
            )
        }
        DahliaWorkspaceChangeNotification.post(workspaceID: workspace.id)
        try BatchAudioCleanupService.discardStagedFiles(stagedAudio)
    }

    private func deleteProjectHierarchyUnlocked(
        id: UUID,
        meetingDisposition: ProjectMeetingDisposition,
        deletesSummaryFiles: Bool
    ) throws -> [BatchAudioCleanupService.StagedFile] {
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
            movePlan = try makeMeetingMovePlan(ids: hierarchyMeetingIds, toProjectId: destinationId)
        } else {
            movePlan = nil
        }

        let trashedSummaries = meetingDisposition == .deleteMeetings && deletesSummaryFiles
            ? try trashTrackedSummaries(projectId: id)
            : []
        let relocations = movePlan?.relocations ?? []
        let stagedAudio: [BatchAudioCleanupService.StagedFile]
        do {
            stagedAudio = try performSummaryRelocations(relocations) {
                try operations.deleteProjectHierarchy(
                    projectId: id,
                    workspaceId: workspace.id,
                    meetingDisposition: meetingDisposition,
                    workspaceExportUpdates: movePlan?.workspaceExportUpdates ?? [],
                    managedAudioRootURL: managedAudioRootURL,
                    restoreStagedAudio: stagedAudioRestorer
                )
            }
        } catch {
            try restoreTrashedSummaries(trashedSummaries)
            throw error
        }
        return stagedAudio
    }

    private func trashTrackedSummaries(projectId: UUID) throws -> [TrashedSummary] {
        guard let workspaceURL = workspace.url else { return [] }
        let meetingIds = try repository.meetingIds(projectHierarchy: projectId, workspaceId: workspace.id)
        guard !meetingIds.isEmpty else { return [] }
        let candidates = try repository.fetchMeetingMoveCandidates(ids: meetingIds, workspaceId: workspace.id)
        let externalPaths = try repository.externalWorkspaceSummaryPaths(
            movingMeetingIds: meetingIds,
            workspaceId: workspace.id
        )
        let externalIdentities = try Set(externalPaths.compactMap {
            try summaryFileResolver($0, workspaceURL).map {
                DahliaWorkspaceFileIdentity.resolve($0, fileManager: fileManager)
            }
        })
        var trashed: [TrashedSummary] = []
        var handled: Set<DahliaWorkspaceFileIdentity> = []
        do {
            for candidate in candidates where candidate.hasWorkspaceExport {
                guard let source = try summaryFileResolver(candidate.workspaceRelativePath, workspaceURL) else { continue }
                guard isInsideWorkspaceAfterResolvingSymlinks(source),
                      pathContainsNoSymlinks(source) else {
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

    package nonisolated static func validatedName(_ name: String) throws -> String {
        try ProjectDomainService.validatedName(name)
    }
}

extension ProjectWorkspaceService {
    private nonisolated func withMutationLock<T>(_ operation: () throws -> T) throws -> T {
        try domain.withMutationLock(operation)
    }

    private func makeMeetingMovePlan(ids: Set<UUID>, toProjectId: UUID?) throws -> ProjectDomainService.MeetingMovePlan {
        try domain.makeMeetingMovePlan(ids: ids, toProjectId: toProjectId)
    }

    private func isInsideWorkspaceAfterResolvingSymlinks(_ url: URL) -> Bool {
        domain.isInsideWorkspaceAfterResolvingSymlinks(url)
    }

    private func pathContainsNoSymlinks(_ url: URL) -> Bool { domain.pathContainsNoSymlinks(url) }
    private func performSummaryRelocations<Result>(
        _ relocations: [ProjectDomainService.SummaryRelocation], operation: () throws -> Result
    ) throws -> Result { try domain.performSummaryRelocations(relocations, operation: operation) }
    private static func moveToTrash(_ url: URL) throws -> URL {
        var trashedURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &trashedURL)
        guard let trashedURL else { throw ProjectWorkspaceError.trashLocationUnavailable }
        return trashedURL as URL
    }
}
