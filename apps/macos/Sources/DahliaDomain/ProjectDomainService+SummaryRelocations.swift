import DahliaFoundation
import DahliaStorage
import Darwin
import Foundation

package extension ProjectDomainService {
    func makeMeetingMovePlan(ids: Set<UUID>, toProjectId: UUID?) throws -> MeetingMovePlan {
        guard !ids.isEmpty else {
            return MeetingMovePlan(meetingIds: [], relocations: [], workspaceExportUpdates: [])
        }

        let candidates = try repository.fetchMeetingMoveCandidates(ids: ids, workspaceId: workspace.id)
            .filter { $0.projectId != toProjectId }
        guard !candidates.isEmpty else {
            return MeetingMovePlan(meetingIds: [], relocations: [], workspaceExportUpdates: [])
        }
        let meetingIds = Set(candidates.map(\.meetingId))
        guard let workspaceURL = workspace.url else {
            return MeetingMovePlan(meetingIds: meetingIds, relocations: [], workspaceExportUpdates: [])
        }
        let destinationDirectory = try summaryDestinationDirectory(toProjectId: toProjectId)
        let externallyReferencedSources = try externalSummaryIdentities(meetingIds: meetingIds, workspaceURL: workspaceURL)
        var relocations: [SummaryRelocation] = []
        var updates: [ProjectStore.MeetingWorkspaceExportUpdate] = []
        var destinationPaths: Set<String> = []
        var destinationBySource: [DahliaWorkspaceFileIdentity: URL] = [:]

        for candidate in candidates where candidate.hasWorkspaceExport {
            guard let sourceURL = try summaryFileResolver(candidate.workspaceRelativePath, workspaceURL) else {
                updates.append(.init(meetingId: candidate.meetingId, relativePath: nil))
                continue
            }
            try validateSummarySource(sourceURL)

            try validateOutputDirectory(destinationDirectory)
            let destinationURL = destinationDirectory
                .appending(path: sourceURL.lastPathComponent, directoryHint: .notDirectory)
                .standardizedFileURL
            let standardizedSourceURL = sourceURL.standardizedFileURL
            guard let relativePath = WorkspaceSummaryFileLocator.relativePath(
                for: destinationURL,
                workspaceURL: workspaceURL
            ) else {
                updates.append(.init(meetingId: candidate.meetingId, relativePath: nil))
                continue
            }

            updates.append(.init(meetingId: candidate.meetingId, relativePath: relativePath))
            guard standardizedSourceURL != destinationURL else { continue }

            let sourceIdentity = DahliaWorkspaceFileIdentity.resolve(
                standardizedSourceURL,
                fileManager: fileManager
            )
            guard !externallyReferencedSources.contains(sourceIdentity) else {
                throw ProjectWorkspaceError.summaryFileShared(sourceURL.lastPathComponent)
            }
            if let plannedDestination = destinationBySource[sourceIdentity] {
                guard plannedDestination == destinationURL else {
                    throw ProjectWorkspaceError.summaryFileAlreadyExists(destinationURL.lastPathComponent)
                }
                continue
            }

            let destinationKey = DahliaProjectName.siblingKey(destinationURL.path)
            let conflictsWithExistingFile = try destinationConflicts(
                destinationURL,
                sourceIdentity: sourceIdentity
            )
            if !destinationPaths.insert(destinationKey).inserted
                || conflictsWithExistingFile {
                throw ProjectWorkspaceError.summaryFileAlreadyExists(destinationURL.lastPathComponent)
            }
            if fileManager.fileExists(atPath: destinationURL.path),
               DahliaWorkspaceFileIdentity.resolve(destinationURL, fileManager: fileManager) == sourceIdentity {
                destinationBySource[sourceIdentity] = destinationURL
                continue
            }
            destinationBySource[sourceIdentity] = destinationURL
            relocations.append(.init(sourceURL: standardizedSourceURL, destinationURL: destinationURL))
        }

        return MeetingMovePlan(
            meetingIds: meetingIds,
            relocations: relocations,
            workspaceExportUpdates: updates
        )
    }

    func summaryDestinationDirectory(toProjectId: UUID?) throws -> URL {
        let destinationDirectory: URL
        if let toProjectId {
            guard let destination = try repository.fetchProject(id: toProjectId),
                  destination.workspaceId == workspace.id
            else {
                throw ProjectWorkspaceError.invalidMoveDestination
            }
            destinationDirectory = try projectURL(path: destination.path)
        } else {
            guard let workspaceURL = workspace.url else { throw ProjectWorkspaceError.invalidMoveDestination }
            destinationDirectory = workspaceURL
        }
        return destinationDirectory
    }

    func projectSummaryMovePlan(
        projectId: UUID,
        oldPrefix: String,
        newPrefix: String
    ) throws -> ProjectSummaryMovePlan {
        guard let workspaceURL = workspace.url else {
            return ProjectSummaryMovePlan(relocations: [], workspaceExportUpdates: [])
        }
        let meetingIds = try repository.meetingIds(projectHierarchy: projectId, workspaceId: workspace.id)
        guard !meetingIds.isEmpty else {
            return ProjectSummaryMovePlan(relocations: [], workspaceExportUpdates: [])
        }
        let candidates = try repository.fetchMeetingMoveCandidates(ids: meetingIds, workspaceId: workspace.id)
        let projects = try repository.fetchAllProjects(workspaceId: workspace.id)
        let projectPaths = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0.path) })
        let protectedIdentities = try protectedProjectSummaryIdentities(
            candidates: candidates,
            projectPaths: projectPaths,
            meetingIds: meetingIds
        )

        var relocations: [SummaryRelocation] = []
        var updates: [ProjectStore.MeetingWorkspaceExportUpdate] = []
        var destinations: Set<String> = []
        var destinationBySource: [DahliaWorkspaceFileIdentity: URL] = [:]
        for candidate in candidates where candidate.hasWorkspaceExport {
            guard let projectId = candidate.projectId,
                  let oldProjectPath = projectPaths[projectId] else { continue }
            let newProjectPath = oldProjectPath == oldPrefix
                ? newPrefix
                : newPrefix + oldProjectPath.dropFirst(oldPrefix.count)
            guard let storedPath = candidate.workspaceRelativePath else {
                updates.append(.init(meetingId: candidate.meetingId, relativePath: nil))
                continue
            }
            let oldDirectoryPrefix = oldProjectPath + "/"
            guard storedPath.hasPrefix(oldDirectoryPrefix) else {
                // Legacy exports that do not follow the derived Project path remain at their stored location.
                continue
            }
            let suffix = storedPath.dropFirst(oldDirectoryPrefix.count)
            guard !suffix.isEmpty else {
                updates.append(.init(meetingId: candidate.meetingId, relativePath: nil))
                continue
            }
            let destinationRelativePath = "\(newProjectPath)/\(suffix)"
            guard let resolvedSourceURL = try summaryFileResolver(storedPath, workspaceURL) else {
                updates.append(.init(meetingId: candidate.meetingId, relativePath: nil))
                continue
            }
            guard isInsideWorkspaceAfterResolvingSymlinks(resolvedSourceURL),
                  pathContainsNoSymlinks(resolvedSourceURL) else {
                throw ProjectWorkspaceError.invalidMoveDestination
            }
            let destinationURL = workspaceURL
                .appending(path: destinationRelativePath, directoryHint: .notDirectory)
                .standardizedFileURL
            try validateOutputDirectory(destinationURL.deletingLastPathComponent())
            updates.append(.init(
                meetingId: candidate.meetingId,
                relativePath: destinationRelativePath
            ))
            let sourceURL = resolvedSourceURL.standardizedFileURL
            guard sourceURL != destinationURL else { continue }

            if let relocation = try projectSummaryRelocation(
                sourceURL: sourceURL,
                destinationURL: destinationURL,
                protectedIdentities: protectedIdentities,
                destinations: &destinations,
                destinationBySource: &destinationBySource
            ) {
                relocations.append(relocation)
            }
        }
        return ProjectSummaryMovePlan(
            relocations: relocations,
            workspaceExportUpdates: updates
        )
    }

    func protectedProjectSummaryIdentities(
        candidates: [ProjectStore.MeetingMoveCandidate],
        projectPaths: [UUID: String],
        meetingIds: Set<UUID>
    ) throws -> Set<DahliaWorkspaceFileIdentity> {
        guard let workspaceURL = workspace.url else { return [] }
        let fileManager = FileManager.default
        let externalPaths = try repository.externalWorkspaceSummaryPaths(
            movingMeetingIds: meetingIds,
            workspaceId: workspace.id
        )
        let externalIdentities = try Set(externalPaths.compactMap {
            try summaryFileResolver($0, workspaceURL).map {
                DahliaWorkspaceFileIdentity.resolve($0, fileManager: fileManager)
            }
        })
        let retainedIdentities: Set<DahliaWorkspaceFileIdentity> = try Set(candidates.compactMap { candidate in
            guard candidate.hasWorkspaceExport,
                  let projectId = candidate.projectId,
                  let projectPath = projectPaths[projectId],
                  let storedPath = candidate.workspaceRelativePath,
                  !storedPath.hasPrefix(projectPath + "/"),
                  let sourceURL = try summaryFileResolver(storedPath, workspaceURL)
            else {
                return nil
            }
            return DahliaWorkspaceFileIdentity.resolve(sourceURL, fileManager: fileManager)
        })
        return externalIdentities.union(retainedIdentities)
    }

    func validateOutputDirectory(_ directory: URL) throws {
        let fileManager = FileManager.default
        guard let root = workspace.url?.standardizedFileURL else {
            throw ProjectWorkspaceError.invalidMoveDestination
        }
        let candidate = directory.standardizedFileURL
        let rootComponents = root.pathComponents
        guard candidate.pathComponents.starts(with: rootComponents) else {
            throw ProjectWorkspaceError.invalidMoveDestination
        }

        var current = root
        for component in candidate.pathComponents.dropFirst(rootComponents.count) {
            current.append(path: component, directoryHint: .isDirectory)
            guard fileManager.fileExists(atPath: current.path) else {
                guard isInsideWorkspaceAfterResolvingSymlinks(current) else {
                    throw ProjectWorkspaceError.invalidMoveDestination
                }
                return
            }
            let values = try current.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true,
                  values.isSymbolicLink != true,
                  isInsideWorkspaceAfterResolvingSymlinks(current) else {
                throw ProjectWorkspaceError.invalidMoveDestination
            }
        }
        guard isDirectoryInsideWorkspace(candidate) else {
            throw ProjectWorkspaceError.invalidMoveDestination
        }
    }

    func destinationConflicts(
        _ destination: URL,
        sourceIdentity: DahliaWorkspaceFileIdentity
    ) throws -> Bool {
        let fileManager = FileManager.default
        let directory = destination.deletingLastPathComponent()
        guard fileManager.fileExists(atPath: directory.path) else { return false }
        let destinationKey = DahliaProjectName.siblingKey(destination.lastPathComponent)
        for entry in try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) where DahliaProjectName.siblingKey(entry.lastPathComponent) == destinationKey {
            if DahliaWorkspaceFileIdentity.resolve(entry, fileManager: fileManager) != sourceIdentity {
                return true
            }
        }
        return false
    }

    func isDirectoryInsideWorkspace(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            && isInsideWorkspaceAfterResolvingSymlinks(url)
            && pathContainsNoSymlinks(url)
    }

    func isInsideWorkspaceAfterResolvingSymlinks(_ url: URL) -> Bool {
        guard let workspacePath = workspace.url?.resolvingSymlinksInPath().standardizedFileURL.path else { return false }
        let candidatePath = url.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = workspacePath.hasSuffix("/") ? workspacePath : workspacePath + "/"
        return candidatePath == workspacePath || candidatePath.hasPrefix(prefix)
    }

    func pathContainsNoSymlinks(_ url: URL) -> Bool {
        guard let root = workspace.url?.standardizedFileURL else { return false }
        let candidate = url.standardizedFileURL
        let rootComponents = root.pathComponents
        let candidateComponents = candidate.pathComponents
        guard candidateComponents.starts(with: rootComponents) else { return false }

        var current = root
        for component in candidateComponents.dropFirst(rootComponents.count) {
            current.append(path: component)
            guard let values = try? current.resourceValues(forKeys: [.isSymbolicLinkKey]),
                  values.isSymbolicLink != true else {
                return false
            }
        }
        return true
    }

    static func resolveSummaryFile(storedRelativePath: String?, workspaceURL: URL) throws -> URL? {
        guard let storedRelativePath else { return nil }
        guard let fileURL = WorkspaceSummaryFileLocator.fileURL(for: storedRelativePath, workspaceURL: workspaceURL) else {
            throw ProjectWorkspaceError.summaryFileOutsideWorkspace(
                workspaceURL.appending(path: storedRelativePath).standardizedFileURL.path
            )
        }
        guard fileURL.pathExtension.lowercased() == "md" else { return nil }

        do {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return values.isRegularFile == true && values.isSymbolicLink != true ? fileURL : nil
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return nil
        } catch let error as POSIXError where error.code == .ENOENT {
            return nil
        }
    }

    // File system and SQLite operations cannot share a transaction. Runtime failures are compensated here.

    private func externalSummaryIdentities(meetingIds: Set<UUID>, workspaceURL: URL) throws -> Set<DahliaWorkspaceFileIdentity> {
        let externalSummaryPaths = try repository.externalWorkspaceSummaryPaths(
            movingMeetingIds: meetingIds,
            workspaceId: workspace.id
        )
        return try Set(externalSummaryPaths.compactMap { relativePath
                -> DahliaWorkspaceFileIdentity? in
            guard let url = try summaryFileResolver(relativePath, workspaceURL) else { return nil }
            return DahliaWorkspaceFileIdentity.resolve(url, fileManager: fileManager)
        })
    }

    private func projectSummaryRelocation(
        sourceURL: URL,
        destinationURL: URL,
        protectedIdentities: Set<DahliaWorkspaceFileIdentity>,
        destinations: inout Set<String>,
        destinationBySource: inout [DahliaWorkspaceFileIdentity: URL]
    ) throws -> SummaryRelocation? {
        let sourceIdentity = DahliaWorkspaceFileIdentity.resolve(sourceURL, fileManager: FileManager.default)
        guard !protectedIdentities.contains(sourceIdentity) else {
            throw ProjectWorkspaceError.summaryFileShared(sourceURL.lastPathComponent)
        }
        if let existingDestination = destinationBySource[sourceIdentity] {
            guard existingDestination == destinationURL else {
                throw ProjectWorkspaceError.summaryFileAlreadyExists(destinationURL.lastPathComponent)
            }
            return nil
        }
        let destinationKey = DahliaProjectName.siblingKey(destinationURL.path)
        guard destinations.insert(destinationKey).inserted,
              try !destinationConflicts(
                  destinationURL,
                  sourceIdentity: sourceIdentity
              ) else {
            throw ProjectWorkspaceError.summaryFileAlreadyExists(destinationURL.lastPathComponent)
        }
        if FileManager.default.fileExists(atPath: destinationURL.path),
           DahliaWorkspaceFileIdentity.resolve(destinationURL, fileManager: FileManager.default) == sourceIdentity {
            destinationBySource[sourceIdentity] = destinationURL
            return nil
        }
        destinationBySource[sourceIdentity] = destinationURL
        return .init(sourceURL: sourceURL, destinationURL: destinationURL)
    }

    private func validateSummarySource(_ sourceURL: URL) throws {
        guard isInsideWorkspaceAfterResolvingSymlinks(sourceURL),
              pathContainsNoSymlinks(sourceURL) else {
            throw ProjectWorkspaceError.invalidMoveDestination
        }
    }

}
