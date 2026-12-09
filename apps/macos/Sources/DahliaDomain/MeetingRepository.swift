import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Compatibility facade for feature stores and coordinated file/database deletion.
@MainActor
// Query methods share one MainActor-isolated database boundary.

package final class MeetingRepository {
    package typealias MeetingMoveCandidate = ProjectStore.MeetingMoveCandidate

    package typealias MeetingWorkspaceExportUpdate = ProjectStore.MeetingWorkspaceExportUpdate

    package nonisolated static func updateWorkspaceExports(
        _ updates: [MeetingWorkspaceExportUpdate],
        forMeetingIds meetingIds: Set<UUID>,
        in db: Database
    ) throws {
        try ProjectStore.updateWorkspaceExports(updates, forMeetingIds: meetingIds, in: db)
    }

    package nonisolated var workspaces: WorkspaceStore { WorkspaceStore(database: dbQueue) }

    package nonisolated let reads: MeetingReadStore
    package nonisolated let writes: MeetingWriteStore
    package nonisolated let projectStore: ProjectStore
    private nonisolated let projectOperations: ProjectOperationsStore
    private nonisolated let workspaceTransfer: WorkspaceTransferStore
    private nonisolated let providerSettings: ProviderAccountSettingsStore
    nonisolated let dbQueue: any DatabaseWriter
    package nonisolated var recordingAudioMetadata: RecordingAudioMetadataStore { RecordingAudioMetadataStore(database: dbQueue) }
    package nonisolated var databaseIdentity: ObjectIdentifier { ObjectIdentifier(dbQueue) }

    package nonisolated init(dbQueue: any DatabaseWriter) {
        self.dbQueue = dbQueue
        projectStore = ProjectStore(dbQueue: dbQueue)
        projectOperations = ProjectOperationsStore(dbQueue: dbQueue)
        workspaceTransfer = WorkspaceTransferStore(dbQueue: dbQueue)
        providerSettings = ProviderAccountSettingsStore(dbQueue: dbQueue)
        reads = MeetingReadStore(database: dbQueue)
        writes = MeetingWriteStore(database: dbQueue)
    }

    // MARK: - Workspaces

    package nonisolated func fetchLatestLocalAccountWorkspace() async throws -> WorkspaceRecord? {
        try await workspaces.fetchLatestLocalAccountWorkspace()
    }

    /// 全ワークスペースを最終オープン日時の降順で取得する。
    package nonisolated func fetchAllWorkspaces() throws -> [WorkspaceRecord] {
        try workspaces.fetchAllWorkspaces()
    }

    /// UI をブロックせず、全ワークスペースを最終オープン日時の降順で取得する。
    package nonisolated func fetchAllWorkspacesAsync() async throws -> [WorkspaceRecord] {
        try await workspaces.fetchAllWorkspacesAsync()
    }

    /// 最後にオープンしたワークスペースを取得する。
    package func fetchLastOpenedWorkspace() throws -> WorkspaceRecord? {
        try workspaces.fetchLastOpenedWorkspace()
    }

    /// ワークスペースを登録する。
    package nonisolated func insertWorkspace(_ workspace: WorkspaceRecord) throws {
        try workspaces.insertWorkspace(workspace)
    }

    /// UI をブロックせず、ワークスペースを登録する。
    package nonisolated func insertWorkspaceAsync(_ workspace: WorkspaceRecord) async throws {
        try await workspaces.insertWorkspaceAsync(workspace)
    }

    /// ワークスペースの表示名を更新する。
    package nonisolated func updateWorkspaceName(id: UUID, name: String, appearance: ProjectAppearance? = nil) async throws -> WorkspaceRecord? {
        try await workspaces.updateWorkspaceName(id: id, name: name, appearance: appearance)
    }

    /// Device-local export folder. This never produces a Server transaction.
    package nonisolated func updateWorkspacePath(id: UUID, path: String?) async throws -> WorkspaceRecord? {
        try await workspaces.updateWorkspacePath(id: id, path: path)
    }

    /// The app's account's oldest workspace, or `created` inserted when it has none.
    package nonisolated func accountWorkspace(creating created: WorkspaceRecord) async throws -> WorkspaceRecord {
        try await workspaces.accountWorkspace(creating: created)
    }

    package nonisolated func updateWorkspaceOutputLanguage(
        id: UUID,
        language: SummaryLanguage,
        expected: SummaryLanguage? = nil,
        isCurrent: @escaping @Sendable () -> Bool = { true }
    ) async throws -> WorkspaceRecord? {
        try await workspaces.updateWorkspaceOutputLanguage(id: id, language: language, expected: expected, isCurrent: isCurrent)
    }

    package nonisolated func updateWorkspaceAISettings(_ settings: WorkspaceAISettingsSnapshot) async throws -> WorkspaceRecord? {
        try await workspaces.updateWorkspaceAISettings(settings)
    }

    package nonisolated func backfillWorkspaceAISettings(_ settings: WorkspaceAISettingsLegacyValues) async throws {
        try await workspaces.backfillWorkspaceAISettings(settings)
    }

    /// ワークスペースを削除する（関連プロジェクト・ミーティングもカスケード削除）。
    package nonisolated func deleteWorkspace(id: UUID) throws {
        let meetingIds = try meetingIds(workspaceId: id)
        try ensureNoLiveSegmentedAudio(meetingIds: Set(meetingIds))
        let audioTargets = try BatchAudioCleanupService.deletionTargets(workspaceId: id, dbQueue: dbQueue)
        try workspaces.validateDeletion(id: id)
        try BatchAudioCleanupService.deleteFiles(audioTargets)
        try workspaces.deleteRows(id: id)
    }

    /// UI をブロックせず、ワークスペースの最終オープン日時を更新する。
    package nonisolated func updateWorkspaceLastOpened(id: UUID) async throws -> WorkspaceRecord? {
        try await workspaces.updateWorkspaceLastOpened(id: id)
    }

    // MARK: - Instructions

    package nonisolated func fetchMeeting(id: UUID) throws -> MeetingRecord? {
        try reads.fetchMeeting(id: id)
    }

    package func renameMeeting(id: UUID, newName: String) throws {
        try writes.renameMeeting(id: id, newName: newName)
    }

    package func deleteMeeting(id: UUID) throws {
        try ensureNoLiveSegmentedAudio(meetingIds: [id])
        let audioTargets = try BatchAudioCleanupService.deletionTargets(meetingIds: [id], dbQueue: dbQueue)
        try BatchAudioCleanupService.deleteFiles(audioTargets)
        try dbQueue.write { db in
            _ = try MeetingRecord.deleteOne(db, key: id)
        }
    }

    /// 複数のミーティングを一括削除する。
    package func deleteMeetings(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        try ensureNoLiveSegmentedAudio(meetingIds: ids)
        let audioTargets = try BatchAudioCleanupService.deletionTargets(meetingIds: ids, dbQueue: dbQueue)
        try BatchAudioCleanupService.deleteFiles(audioTargets)
        try dbQueue.write { db in
            _ = try MeetingRecord.filter(ids.contains(Column("id"))).deleteAll(db)
        }
    }

    package nonisolated func fetchMeetingMoveCandidates(ids: Set<UUID>, workspaceId: UUID) throws -> [MeetingMoveCandidate] {
        try ProjectStore(dbQueue: dbQueue).fetchMeetingMoveCandidates(ids: ids, workspaceId: workspaceId)
    }

    package nonisolated func externalWorkspaceSummaryPaths(
        movingMeetingIds: Set<UUID>,
        workspaceId: UUID
    ) throws -> [String] {
        try ProjectStore(dbQueue: dbQueue).externalWorkspaceSummaryPaths(movingMeetingIds: movingMeetingIds, workspaceId: workspaceId)
    }

    package func commitMeetingMove(
        ids: Set<UUID>,
        toProjectId: UUID?,
        workspaceId: UUID,
        workspaceExportUpdates: [MeetingWorkspaceExportUpdate]
    ) throws {
        try ProjectStore(dbQueue: dbQueue).commitMeetingMove(
            ids: ids,
            toProjectId: toProjectId,
            workspaceId: workspaceId,
            workspaceExportUpdates: workspaceExportUpdates
        )
    }

    package nonisolated func applyGeneratedSummary(
        toMeetingId meetingId: UUID,
        document: SummaryDocument,
        tags: [String],
        expectation: SummaryGenerationExpectation? = nil
    ) throws {
        try writes.applyGeneratedSummary(toMeetingId: meetingId, document: document, tags: tags, expectation: expectation)
    }

    // MARK: - Tags

    package func addTag(name: String, toMeetingId meetingId: UUID, colorHex: String) throws {
        try writes.addTag(name: name, toMeetingId: meetingId, colorHex: colorHex)
    }

    /// 孤立したタグマスタも自動削除する。
    package func removeTag(name: String, fromMeetingId meetingId: UUID) throws {
        try writes.removeTag(name: name, fromMeetingId: meetingId)
    }

    package func fetchTagsForMeeting(id meetingId: UUID) throws -> [TagRecord] {
        try reads.fetchTagsForMeeting(id: meetingId)
    }

    // MARK: - Segments

    package nonisolated func fetchSegments(forMeetingId meetingId: UUID) throws -> [TranscriptContent] {
        try reads.fetchSegments(forMeetingId: meetingId)
    }

    package nonisolated func fetchTranscriptPage(
        forMeetingId meetingId: UUID,
        direction: TranscriptPageDirection,
        limit: Int
    ) throws -> TranscriptWindow {
        try reads.fetchTranscriptPage(forMeetingId: meetingId, direction: direction, limit: limit)
    }

    package nonisolated func hasTranscriptSegments(forMeetingId meetingId: UUID) throws -> Bool {
        try reads.hasTranscriptSegments(forMeetingId: meetingId)
    }

    // MARK: - Notes

    /// ノートを保存する（insert or update）。
    package nonisolated func upsertNote(_ note: MeetingNoteRecord) throws {
        try writes.upsertNote(note)
    }

    // MARK: - Screenshots

    package nonisolated func fetchScreenshots(forMeetingId meetingId: UUID) throws -> [MeetingScreenshotRecord] {
        try reads.fetchScreenshots(forMeetingId: meetingId)
    }

    /// Summary input excludes screenshots that image analysis found to have no shared material.
    package nonisolated func fetchSummaryScreenshots(forMeetingId meetingId: UUID) throws -> [MeetingScreenshotRecord] {
        try reads.fetchSummaryScreenshots(forMeetingId: meetingId)
    }

    package func deleteScreenshots(ids: Set<UUID>, meetingId: UUID) async throws -> [MeetingScreenshotRecord] {
        try await writes.deleteScreenshots(ids: ids, meetingId: meetingId)
    }

    // MARK: - Summaries

    package func fetchSummary(forMeetingId meetingId: UUID) throws -> SummaryContent? {
        try reads.fetchSummary(forMeetingId: meetingId)
    }

    package nonisolated func updateSummaryWorkspaceRelativePath(
        forMeetingId meetingId: UUID, relativePath: String?, expectedWorkspaceID: UUID? = nil
    ) throws {
        try writes.updateSummaryWorkspaceRelativePath(forMeetingId: meetingId, relativePath: relativePath, expectedWorkspaceID: expectedWorkspaceID)
    }

    package func fetchSummaryWorkspaceRelativePath(forMeetingId meetingId: UUID) throws -> String? {
        try reads.fetchSummaryWorkspaceRelativePath(forMeetingId: meetingId)
    }

    package func fetchSummaryExport(
        forMeetingId meetingId: UUID,
        type: SummaryExportType
    ) throws -> SummaryExportRecord? {
        try reads.fetchSummaryExport(forMeetingId: meetingId, type: type)
    }

    package func fetchCalendarEvent(forMeetingId meetingId: UUID) throws -> CalendarEventRecord? {
        try reads.fetchCalendarEvent(forMeetingId: meetingId)
    }

    package func fetchChatContext(
        id meetingId: UUID
    ) async throws -> (meeting: MeetingRecord?, calendarEvent: CalendarEventRecord?) {
        try await reads.fetchChatContext(id: meetingId)
    }

    /// サマリーを保存する（insert or update）。
    package nonisolated func upsertSummary(_ summary: SummaryContent) throws {
        try writes.upsertSummary(summary)
    }

    /// Makes a retained version the current summary by moving the current marker; no version is added.
    /// A Workspace with a folder keeps one exported file per meeting and only overwrites it, so it has no promotion.
    package nonisolated func promoteSummary(meetingID: UUID, version: Int) throws {
        try writes.promoteSummary(meetingID: meetingID, version: version)
    }

    // MARK: - Composite

    /// ミーティング詳細をまとめて取得する（単一トランザクション）。
    package typealias MeetingDetail = MeetingReadStore.MeetingDetail

    package nonisolated func fetchMeetingDetail(id meetingId: UUID) throws -> MeetingDetail {
        try reads.fetchMeetingDetail(id: meetingId)
    }

}

package extension MeetingRepository {
    /// 現在の Workspace にある同一予定の最新 Meeting を返し、観測した予定情報も更新する。
    func resolveMeetingIdForCalendarEvent(
        _ event: CalendarEvent,
        workspaceId: UUID,
        observedAt: Date = .now
    ) throws -> UUID? {
        try writes.resolveMeetingIdForCalendarEvent(event, workspaceId: workspaceId, observedAt: observedAt)
    }
}

package extension MeetingRepository {

    nonisolated func ensureNoLiveSegmentedAudio(meetingIds: Set<UUID>) throws {
        guard !meetingIds.isEmpty else { return }
        let sessionIds = try recordingSessionIds(meetingIds: meetingIds)
        guard !sessionIds.isEmpty else { return }
        let count = try dbQueue.read { db in
            try RecordingAudioSegmentRecord
                .filter(sessionIds.contains(Column("recordingSessionId")))
                .filter(Column("state") != RecordingAudioSegmentState.purged.rawValue)
                .fetchCount(db)
        }
        guard count == 0 else { throw RecordingAudioStoreError.invalidState }
    }

    nonisolated func recordingSessionIds(meetingIds: Set<UUID>) throws -> [UUID] {
        guard !meetingIds.isEmpty else { return [] }
        return try dbQueue.read { db in
            try UUID.fetchAll(
                db,
                sql: "SELECT id FROM recording_sessions WHERE meetingId IN (\(meetingIds.map { _ in "?" }.joined(separator: ",")))",
                arguments: StatementArguments(meetingIds)
            )
        }
    }

    nonisolated func meetingIds(workspaceId: UUID) throws -> [UUID] {
        try dbQueue.read { db in
            try UUID.fetchAll(db, sql: "SELECT id FROM meetings WHERE workspace_id = ?", arguments: [workspaceId])
        }
    }
}

package extension MeetingRepository {
    nonisolated func fetchAllProjects(workspaceId: UUID) throws -> [ProjectRecord] {
        try projectOperations.fetchAllProjects(workspaceId: workspaceId)
    }

    nonisolated func meetingIds(projectHierarchy projectId: UUID, workspaceId: UUID) throws -> Set<UUID> {
        try projectOperations.meetingIds(projectHierarchy: projectId, workspaceId: workspaceId)
    }

    nonisolated func fetchProject(id: UUID) throws -> ProjectRecord? {
        try projectOperations.fetchProject(id: id)
    }

    func createProject(
        workspaceId: UUID,
        parentProjectId: UUID?,
        name: String,
        description: String,
        projectType: ProjectType?,
        appearance: ProjectAppearance? = nil
    ) throws -> ProjectRecord {
        try projectOperations.createProject(
            workspaceId: workspaceId,
            parentProjectId: parentProjectId,
            name: name,
            description: description,
            projectType: projectType,
            appearance: appearance
        )
    }

    nonisolated func updateProject(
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
        try projectOperations.updateProject(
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

    func fetchOrCreateProject(name: String, workspaceId: UUID) throws -> ProjectRecord {
        try projectOperations.fetchOrCreateProject(name: name, workspaceId: workspaceId)
    }

    func updateProjectLocation(
        id: UUID,
        workspaceId: UUID,
        parentProjectId: UUID?,
        name: String,
        workspaceExportUpdates: [MeetingWorkspaceExportUpdate],
        expectedRevision: Int? = nil
    ) throws -> ProjectRecord {
        try projectOperations.updateProjectLocation(
            id: id,
            workspaceId: workspaceId,
            parentProjectId: parentProjectId,
            name: name,
            workspaceExportUpdates: workspaceExportUpdates,
            expectedRevision: expectedRevision
        )
    }

    func deleteProject(id: UUID) throws {
        try projectOperations.deleteProject(id: id)
    }

    func updateProjectDescription(
        id: UUID,
        workspaceId: UUID,
        description: String,
        expectedRevision: Int? = nil
    ) throws -> Bool {
        try projectOperations.updateProjectDescription(id: id, workspaceId: workspaceId, description: description, expectedRevision: expectedRevision)
    }

    func updateRootProjectType(
        id: UUID,
        workspaceId: UUID,
        projectType: ProjectType,
        expectedRevision: Int? = nil
    ) throws -> ProjectRecord {
        try projectOperations.updateRootProjectType(id: id, workspaceId: workspaceId, projectType: projectType, expectedRevision: expectedRevision)
    }

    func deleteProjectHierarchy(
        projectId: UUID,
        workspaceId: UUID,
        meetingDisposition: ProjectMeetingDisposition,
        workspaceExportUpdates: [MeetingWorkspaceExportUpdate] = [],
        managedAudioRootURL: URL = BatchAudioStorage.managedRootURL,
        restoreStagedAudio: ([BatchAudioCleanupService.StagedFile]) throws -> Void =
            BatchAudioCleanupService.restoreStagedFiles
    ) throws -> [BatchAudioCleanupService.StagedFile] {
        try projectOperations.deleteProjectHierarchy(
            projectId: projectId,
            workspaceId: workspaceId,
            meetingDisposition: meetingDisposition,
            workspaceExportUpdates: workspaceExportUpdates,
            managedAudioRootURL: managedAudioRootURL,
            restoreStagedAudio: restoreStagedAudio
        )
    }

    nonisolated func transferWorkspaceAfterLocalSaves(id: UUID, destinationID: UUID) async throws {
        try await workspaceTransfer.transferAndDeleteWorkspace(id: id, destinationID: destinationID)
    }

    nonisolated func fetchProviderAccountSettings(id: UUID) async throws -> ProviderAccountSettings {
        try await providerSettings.fetchProviderAccountSettings(id: id)
    }

    nonisolated func saveDatabricksCatalogSchema(
        _ value: DatabricksCatalogSchema?,
        accountID: UUID,
        validate: @escaping @Sendable () throws -> Void = {}
    ) async throws {
        try await providerSettings.saveDatabricksCatalogSchema(value, accountID: accountID, validate: validate)
    }

    nonisolated func saveGoogleDriveLocation(_ value: GoogleDriveStorageLocation, accountID: UUID) async throws {
        try await providerSettings.saveGoogleDriveLocation(value, accountID: accountID)
    }
}
