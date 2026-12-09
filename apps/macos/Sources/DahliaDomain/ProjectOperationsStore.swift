import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

// MARK: - Projects

@MainActor
package struct ProjectOperationsStore {
    private let dbQueue: any DatabaseWriter

    package nonisolated init(dbQueue: any DatabaseWriter) { self.dbQueue = dbQueue }

    package typealias MeetingWorkspaceExportUpdate = ProjectStore.MeetingWorkspaceExportUpdate

    private nonisolated static func updateWorkspaceExports(
        _ updates: [MeetingWorkspaceExportUpdate], forMeetingIds ids: Set<UUID>, in db: Database
    ) throws {
        try ProjectStore.updateWorkspaceExports(updates, forMeetingIds: ids, in: db)
    }

    /// 指定ワークスペースのプロジェクトを論理パス順で取得する。
    package nonisolated func fetchAllProjects(workspaceId: UUID) throws -> [ProjectRecord] {
        try ProjectStore(dbQueue: dbQueue).fetchAllProjects(workspaceId: workspaceId)
    }

    package nonisolated func meetingIds(projectHierarchy projectId: UUID, workspaceId: UUID) throws -> Set<UUID> {
        try ProjectStore(dbQueue: dbQueue).meetingIds(projectHierarchy: projectId, workspaceId: workspaceId)
    }

    package nonisolated func fetchProject(id: UUID) throws -> ProjectRecord? {
        try ProjectStore(dbQueue: dbQueue).fetchProject(id: id)
    }

    package func createProject(
        workspaceId: UUID,
        parentProjectId: UUID?,
        name: String,
        description: String,
        projectType: ProjectType?,
        appearance: ProjectAppearance? = nil
    ) throws -> ProjectRecord {
        try ProjectStore(dbQueue: dbQueue).createProject(
            workspaceId: workspaceId,
            parentProjectId: parentProjectId,
            name: name,
            description: description,
            projectType: projectType,
            appearance: appearance
        )
    }

    package nonisolated func updateProject(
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
        try ProjectStore(dbQueue: dbQueue).updateProject(
            id: id,
            workspaceId: workspaceId,
            parentProjectId: parentProjectId,
            name: name,
            description: description,
            projectType: projectType,
            workspaceExportUpdates: workspaceExportUpdates,
            expectedRevision: expectedRevision,
            appearance: appearance
        )
    }

    /// 指定名のプロジェクトを取得し、存在しなければ作成して返す。
    package func fetchOrCreateProject(name: String, workspaceId: UUID) throws -> ProjectRecord {
        try dbQueue.write { db in
            guard let name = DahliaProjectName.normalizedName(name) else {
                throw ProjectWorkspaceError.invalidName
            }
            let siblingKey = DahliaProjectName.siblingKey(name)
            if let existing = try ProjectRecord
                .filter(
                    Column("workspace_id") == workspaceId
                        && Column("parentProjectId") == nil
                        && Column("nameKey") == siblingKey
                )
                .fetchOne(db) {
                return try ProjectRecord.fetchResolved(id: existing.id, in: db) ?? existing
            }
            let project = ProjectRecord(
                id: .v7(),
                workspaceId: workspaceId,
                parentProjectId: nil,
                name: name,
                createdAt: .now,
                projectType: .undefined
            )
            try project.insert(db)
            return try ProjectRecord.fetchResolved(id: project.id, in: db) ?? project
        }
    }

    /// Updates one canonical parent/name relation without deriving identity from a path or directory.
    package func updateProjectLocation(
        id: UUID,
        workspaceId: UUID,
        parentProjectId: UUID?,
        name: String,
        workspaceExportUpdates: [MeetingWorkspaceExportUpdate],
        expectedRevision: Int? = nil
    ) throws -> ProjectRecord {
        try ProjectStore(dbQueue: dbQueue).updateProjectLocation(
            id: id,
            workspaceId: workspaceId,
            parentProjectId: parentProjectId,
            name: name,
            workspaceExportUpdates: workspaceExportUpdates,
            expectedRevision: expectedRevision
        )
    }

    package func deleteProject(id: UUID) throws {
        try dbQueue.write { db in
            _ = try ProjectRecord.deleteOne(db, key: id)
        }
    }

    @discardableResult
    package func updateProjectDescription(
        id: UUID,
        workspaceId: UUID,
        description: String,
        expectedRevision: Int? = nil
    ) throws -> Bool {
        try ProjectStore(dbQueue: dbQueue).updateProjectDescription(
            id: id,
            workspaceId: workspaceId,
            description: description,
            expectedRevision: expectedRevision
        )
    }

    package func updateRootProjectType(
        id: UUID,
        workspaceId: UUID,
        projectType: ProjectType,
        expectedRevision: Int? = nil
    ) throws -> ProjectRecord {
        try ProjectStore(dbQueue: dbQueue).updateRootProjectType(
            id: id,
            workspaceId: workspaceId,
            projectType: projectType,
            expectedRevision: expectedRevision
        )
    }

    package func deleteProjectHierarchy(
        projectId: UUID,
        workspaceId: UUID,
        meetingDisposition: ProjectMeetingDisposition,
        workspaceExportUpdates: [MeetingWorkspaceExportUpdate] = [],
        managedAudioRootURL: URL = BatchAudioStorage.managedRootURL,
        restoreStagedAudio: ([BatchAudioCleanupService.StagedFile]) throws -> Void =
            BatchAudioCleanupService.restoreStagedFiles
    ) throws -> [BatchAudioCleanupService.StagedFile] {
        let meetingIds = try dbQueue.read { db in
            let projectIds = try ProjectRecord.hierarchy(projectId: projectId, workspaceId: workspaceId, in: db).map(\.id)
            guard !projectIds.isEmpty else { return Set<UUID>() }
            return try UUID.fetchSet(
                db,
                sql: "SELECT id FROM meetings WHERE projectId IN (\(projectIds.map { _ in "?" }.joined(separator: ",")))",
                arguments: StatementArguments(projectIds)
            )
        }

        let audioTargets: [BatchAudioCleanupService.DeletionTarget]
        let segmentedAudioLease: RecordingAudioFileLease.Lease?
        if meetingDisposition == .deleteMeetings {
            segmentedAudioLease = try RecordingAudioFileLease.acquireParentDeletionLease(
                sessions: recordingSessionsForParentDeletion(meetingIds: meetingIds),
                managedRootURL: managedAudioRootURL
            )
            try ensureNoActiveSegmentedAudio(meetingIds: meetingIds)
            audioTargets = try BatchAudioCleanupService.deletionTargets(
                meetingIds: meetingIds,
                dbQueue: dbQueue
            ) + segmentedAudioDeletionTargets(
                meetingIds: meetingIds,
                managedRootURL: managedAudioRootURL
            )
        } else {
            segmentedAudioLease = nil
            audioTargets = []
        }
        defer { withExtendedLifetime(segmentedAudioLease) {} }
        let stagedAudio = try BatchAudioCleanupService.stageFiles(audioTargets)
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
            do {
                try restoreStagedAudio(stagedAudio)
            } catch let rollbackError {
                throw ProjectWorkspaceError.rollbackFailed(
                    operation: operationError.localizedDescription,
                    rollback: rollbackError.localizedDescription
                )
            }
            throw operationError
        }
        return stagedAudio
    }

    private func ensureNoActiveSegmentedAudio(meetingIds: Set<UUID>) throws {
        guard !meetingIds.isEmpty else { return }
        let count = try dbQueue.read { db in
            try Int.fetchOne(
                db,
                sql: """
                SELECT COUNT(*)
                FROM recording_audio_segments
                JOIN recording_sessions
                  ON recording_sessions.id = recording_audio_segments.recordingSessionId
                WHERE recording_sessions.meetingId IN (\(meetingIds.map { _ in "?" }.joined(separator: ",")))
                  AND recording_audio_segments.state IN (?, ?, ?)
                """,
                arguments: StatementArguments(meetingIds) + [
                    RecordingAudioSegmentState.recording,
                    RecordingAudioSegmentState.finalizing,
                    RecordingAudioSegmentState.purgePending,
                ]
            ) ?? 0
        }
        guard count == 0 else { throw RecordingAudioStoreError.invalidState }
    }

    private func segmentedAudioDeletionTargets(
        meetingIds: Set<UUID>,
        managedRootURL: URL
    ) throws -> [BatchAudioCleanupService.DeletionTarget] {
        guard !meetingIds.isEmpty else { return [] }
        return try dbQueue.read { db in
            let paths = try String.fetchAll(
                db,
                sql: """
                SELECT DISTINCT recording_audio_segments.finalRelativePath
                FROM recording_audio_segments
                JOIN recording_sessions
                  ON recording_sessions.id = recording_audio_segments.recordingSessionId
                WHERE recording_sessions.meetingId IN (\(meetingIds.map { _ in "?" }.joined(separator: ",")))
                  AND recording_audio_segments.state <> ?
                """,
                arguments: StatementArguments(meetingIds) + [RecordingAudioSegmentState.purged]
            )
            return paths.map {
                BatchAudioCleanupService.DeletionTarget(
                    baseURL: managedRootURL,
                    relativePath: $0
                )
            }
        }
    }

    private func recordingSessionsForParentDeletion(
        meetingIds: Set<UUID>
    ) throws -> [RecordingAudioFileLease.Session] {
        guard !meetingIds.isEmpty else { return [] }
        return try dbQueue.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT DISTINCT recording_sessions.id, recording_sessions.meetingId
                FROM recording_sessions
                JOIN recording_audio_segments
                  ON recording_audio_segments.recordingSessionId = recording_sessions.id
                WHERE recording_sessions.meetingId IN (\(meetingIds.map { _ in "?" }.joined(separator: ",")))
                """,
                arguments: StatementArguments(meetingIds)
            ).map { row in
                RecordingAudioFileLease.Session(
                    meetingId: row["meetingId"],
                    sessionId: row["id"]
                )
            }
        }
    }
}
