import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

let sidebarViewModelLogger = AppLogger(category: "SidebarViewModel")

/// サイドバーの状態管理。Workspace 内のミーティング一覧と設定画面で使う補助データを監視する。
@Observable
@MainActor
package final class SidebarViewModel {
    package var artifactPresentation: ArtifactPresentationStore? { dbQueue.map { ArtifactPresentationStore(database: $0) } }

    package var workspaceReads: WorkspaceReadStore? { dbQueue.map { WorkspaceReadStore(database: $0) } }

    package typealias UnprocessedRecordingDiscarder = @MainActor @Sendable (any WriteDatabase, UUID, UUID) async throws -> Bool

    package nonisolated static let meetingPageSize = MeetingListLimits.pageSize
    package nonisolated static let maximumVisibleMeetings = MeetingListLimits.maximumVisible

    package var canEditCurrentWorkspace: Bool {
        currentWorkspace != nil
    }

    // MARK: - Observed State

    /// 現在の workspace に属する全 project のフラット一覧。
    package var flatProjects: [FlatProjectRow] = []
    package internal(set) var areSearchProjectsLoaded = false
    /// SwiftUI の `List(selection:)` と直結するミーティング選択。
    package var selectedMeetingIds: Set<UUID> = [] {
        didSet {
            guard oldValue != selectedMeetingIds else { return }
            startSelectedMeetingObservationIfNeeded()
        }
    }

    /// 別プロセスが同じ Workspace を変更するたびに増える。
    /// GRDB の `ValueObservation` は他プロセスの書き込みを検知しないため、これが跨プロセス更新の合図になる。
    package private(set) var workspaceChangeToken: UInt64 = 0
    package private(set) var searchIndexRevision = 0

    package var meetingSidebarItems: [MeetingSidebarItem] = []
    package var meetingSidebarGroups: [MeetingDateGroup] = []
    package var isMeetingListLoaded = false
    package var isMeetingListLoadingMore = false
    package var meetingListLoadError: String?
    package var hasMoreMeetings = false
    package var meetingSearchCriteria = MeetingSearchCriteria()
    package var meetingSearchItems: [MeetingSidebarItem] = []
    package var meetingSearchGroups: [MeetingDateGroup] = []
    package var isMeetingSearchLoaded = true
    package var isMeetingSearchLoadingMore = false
    package var meetingSearchLoadError: String?
    package var hasMoreMeetingSearchResults = false
    package var isMeetingListLimited = false
    package var isMeetingSearchLimited = false
    package var projectMeetingItemsByKey: [MeetingProjectKey: [MeetingSidebarItem]] = [:]
    package var projectMeetingHasMoreByKey: [MeetingProjectKey: Bool] = [:]
    package var projectMeetingLoadingKeys: Set<MeetingProjectKey> = []
    package var projectMeetingLoadErrors: [MeetingProjectKey: String] = [:]
    package var projectMeetingLimitedKeys: Set<MeetingProjectKey> = []
    package var isProjectMeetingProjectionLoaded = false
    package var isProjectMeetingProjectionLimited = false
    package var projectMeetingProjectionLoadError: String?
    package var projectMeetingUnassignedCount = 0
    package var selectedMeetingDetail: MeetingDetailItem?
    package var selectedMeetingDetailLoadError: String?
    package var meetingReferences: [ChatMeetingReference] = []
    package var isMeetingCatalogLoaded = false
    /// 現在の workspace に属する全 project の集約一覧。
    package var allProjectItems: [ProjectOverviewItem] = [] {
        didSet {
            projectItemsByID = Dictionary(uniqueKeysWithValues: allProjectItems.map { ($0.projectId, $0) })
        }
    }

    @ObservationIgnored private(set) var projectItemsByID: [UUID: ProjectOverviewItem] = [:]
    package internal(set) var isProjectCatalogLoaded = false
    package internal(set) var projectCatalogLoadFailed = false
    /// 現在の workspace に属する全 instructions の一覧。
    package var allInstructions: [InstructionRecord] = []
    package var allWorkspaces: [WorkspaceRecord] = []
    package var allTags: [TagRecord] = []
    package internal(set) var areSearchTagsLoaded = false
    package internal(set) var allAvailableTags: [TagInfo] = []
    package var selectedInstruction: InstructionRecord?
    package var lastError: String?
    package private(set) var unprocessedRecordingItems: [BackupPreflightItem] = []
    package private(set) var unprocessedRecordingsError: String?
    package private(set) var isLoadingUnprocessedRecordings = false

    package var selectedMeetingId: UUID? {
        selectedMeetingIds.count == 1 ? selectedMeetingIds.first : nil
    }

    // MARK: - Active Database & Workspace

    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored private let unprocessedRecordingDiscarder: UnprocessedRecordingDiscarder
    @ObservationIgnored private(set) var appDatabase: AppDatabaseManager?
    package var currentWorkspace: WorkspaceRecord? { settings.currentWorkspace }
    package var dbQueue: (any WriteDatabase)? { appDatabase?.dataStore }

    @ObservationIgnored var meetingRepository: MeetingRepository?
    @ObservationIgnored var projectWorkspaceService: ProjectWorkspaceService?
    @ObservationIgnored private var fileWatcher: TranscriptFileWatcher?
    @ObservationIgnored var meetingListObservation: StoreObservationToken?
    @ObservationIgnored var additionalMeetingRowsObservation: StoreObservationToken?
    @ObservationIgnored var selectedMeetingObservation: StoreObservationToken?
    @ObservationIgnored var meetingReferencesObservation: StoreObservationToken?
    @ObservationIgnored var allTagsObservation: StoreObservationToken?
    @ObservationIgnored var allProjectsObservation: StoreObservationToken?
    @ObservationIgnored var projectCatalogObservationTracker = ProjectCatalogObservationTracker()
    @ObservationIgnored private var unprocessedRecordingsContextGeneration: UInt64 = 0
    @ObservationIgnored private var unprocessedRecordingsRefreshGeneration: UInt64 = 0
    @ObservationIgnored var instructionsObservation: StoreObservationToken?
    @ObservationIgnored var projectObservation: StoreObservationToken?
    @ObservationIgnored var workspaceObservation: StoreObservationToken?
    @ObservationIgnored private var searchIndexObservation: StoreObservationToken?
    @ObservationIgnored private(set) var searchIndexRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var hasObservedSearchIndexRevision = false
    @ObservationIgnored private var summaryExportFileWatcher: SummaryExportFileWatcher?
    @ObservationIgnored private var workspaceChangeObserver: NSObjectProtocol?
    @ObservationIgnored var meetingSearchTask: Task<Void, Never>?
    @ObservationIgnored var meetingPageLoadTask: Task<Void, Never>?
    @ObservationIgnored var projectMeetingObservation: StoreObservationToken?
    @ObservationIgnored var isProjectMeetingProjectionRequested = false
    @ObservationIgnored var projectMeetingLoadTasks: [MeetingProjectKey: Task<Void, Never>] = [:]
    @ObservationIgnored var meetingListCursor: MeetingSidebarCursor?
    @ObservationIgnored var meetingSearchCursor: MeetingSearchCursor?
    @ObservationIgnored var activeMeetingSearchRankingPolicy: MeetingSearchRankingPolicy?
    @ObservationIgnored var meetingInitialPageIDs: [UUID] = []
    @ObservationIgnored var isMeetingCatalogRequested = false
    @ObservationIgnored var meetingListObservationGeneration = 0
    @ObservationIgnored var additionalMeetingRowsObservationGeneration = 0
    @ObservationIgnored var meetingSearchObservationGeneration = 0
    @ObservationIgnored var meetingPageLoadGeneration = 0
    @ObservationIgnored var selectedMeetingObservationGeneration = 0
    @ObservationIgnored var meetingReferencesObservationGeneration = 0
    @ObservationIgnored var projectMeetingObservationGeneration = 0
    @ObservationIgnored var projectMeetingLoadGenerations: [MeetingProjectKey: Int] = [:]
    @ObservationIgnored var projectObservationGeneration = 0
    @ObservationIgnored var tagObservationGeneration = 0

    @ObservationIgnored let mainWindowNavigation: MainWindowNavigation?

    package init(
        mainWindowNavigation: MainWindowNavigation? = nil,
        settings: AppSettings = AppSettings(),
        unprocessedRecordingDiscarder: @escaping UnprocessedRecordingDiscarder = { dbQueue, sessionId, workspaceId in
            try await MeetingRepository(dbQueue: dbQueue).discardUnprocessedBatchSessionSafely(
                id: sessionId,
                expectedWorkspaceId: workspaceId
            )
        }
    ) {
        self.mainWindowNavigation = mainWindowNavigation
        self.settings = settings
        self.unprocessedRecordingDiscarder = unprocessedRecordingDiscarder
    }

    /// プロジェクト名から workspace 内の URL を返す。
    package func projectURL(for name: String) -> URL? {
        currentWorkspace?.url?.appendingPathComponent(name, isDirectory: true)
    }

    package func refreshCurrentWorkspaceFilesystemServices(_ workspace: WorkspaceRecord) {
        guard currentWorkspace?.id == workspace.id,
              let dbQueue,
              let meetingRepository else { return }
        projectWorkspaceService = ProjectWorkspaceService(repository: meetingRepository, workspace: workspace)
        summaryExportFileWatcher?.stopMonitoring()
        fileWatcher?.stopMonitoring()
        summaryExportFileWatcher = nil
        fileWatcher = nil
        guard let workspaceURL = workspace.url else { return }
        let syncService = SummaryExportFileWatcher(workspaceURL: workspaceURL, dbQueue: dbQueue, workspaceId: workspace.id)
        summaryExportFileWatcher = syncService
        syncService.startMonitoring()
        let watcher = TranscriptFileWatcher(dbQueue: dbQueue, workspaceURL: workspaceURL)
        watcher.startMonitoring()
        fileWatcher = watcher
    }

    /// アプリ起動時に AppDatabaseManager とワークスペースを設定する。
    /// 呼び出し前に設定の currentWorkspace を設定しておくこと。
    package func setAppDatabase(_ database: AppDatabaseManager?) {
        appDatabase = database
        meetingRepository = database.map { MeetingRepository(dbQueue: $0.dataStore) }
        projectWorkspaceService = nil

        stopWorkspaceObservations()

        resetWorkspaceProjections()

        resetWorkspaceCursorsAndSelection()

        guard let dbQueue = database?.dataStore else {
            allWorkspaces.removeAll()
            settings.selectedInstructionID = nil
            return
        }

        startWorkspaceObservation(dbQueue: dbQueue)
        startSearchIndexObservation(dbQueue: dbQueue)

        guard let workspace = currentWorkspace else {
            settings.selectedInstructionID = nil
            return
        }

        let workspaceId = workspace.id
        if let meetingRepository {
            projectWorkspaceService = ProjectWorkspaceService(repository: meetingRepository, workspace: workspace)
        }

        if let workspaceURL = workspace.url {
            let syncService = SummaryExportFileWatcher(workspaceURL: workspaceURL, dbQueue: dbQueue, workspaceId: workspaceId)
            summaryExportFileWatcher = syncService
            syncService.startMonitoring()

            let watcher = TranscriptFileWatcher(dbQueue: dbQueue, workspaceURL: workspaceURL)
            watcher.startMonitoring()
            fileWatcher = watcher
        }

        startProjectObservation(dbQueue: dbQueue, workspaceId: workspaceId)
        startMeetingListObservation(dbQueue: dbQueue, workspaceId: workspaceId)
        if isProjectMeetingProjectionRequested {
            startProjectMeetingObservation(dbQueue: dbQueue, workspaceId: workspaceId)
        }
        startTagsObservation(dbQueue: dbQueue)
        startProjectOverviewObservation(dbQueue: dbQueue, workspaceId: workspaceId)
        startInstructionsObservation(dbQueue: dbQueue, workspaceId: workspaceId)
        Task { await refreshUnprocessedRecordings() }
        workspaceChangeObserver = DistributedNotificationCenter.default().addObserver(
            forName: DahliaWorkspaceChangeNotification.name(workspaceID: workspaceId),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self,
                      self.currentWorkspace?.id == workspaceId,
                      let dbQueue = self.dbQueue else { return }
                self.startProjectObservation(dbQueue: dbQueue, workspaceId: workspaceId)
                self.resetMeetingListPagination()
                self.startMeetingListObservation(dbQueue: dbQueue, workspaceId: workspaceId)
                if self.isProjectMeetingProjectionRequested {
                    self.startProjectMeetingObservation(dbQueue: dbQueue, workspaceId: workspaceId)
                }
                if self.isMeetingCatalogRequested {
                    self.startMeetingReferencesObservation(dbQueue: dbQueue, workspaceId: workspaceId)
                }
                self.restartMeetingSearchIfNeeded(dbQueue: dbQueue, workspaceId: workspaceId)
                self.startSelectedMeetingObservationIfNeeded()
                self.startProjectOverviewObservation(dbQueue: dbQueue, workspaceId: workspaceId)
                await self.refreshUnprocessedRecordings()
                self.workspaceChangeToken &+= 1
            }
        }
    }

    private func startSearchIndexObservation(dbQueue: any WriteDatabase) {
        searchIndexObservation?.cancel()
        searchIndexRefreshTask?.cancel()
        let observation = SidebarReadStore(database: dbQueue).searchRevision()
        searchIndexObservation = observation.start(
            onError: { _ in },
            onChange: { [weak self] revision in
                Task { @MainActor [weak self] in
                    guard let self, self.dbQueue === dbQueue else { return }
                    guard self.hasObservedSearchIndexRevision else {
                        self.hasObservedSearchIndexRevision = true
                        self.searchIndexRevision = revision
                        return
                    }
                    guard revision != self.searchIndexRevision else { return }
                    self.searchIndexRevision = revision
                    self.searchIndexRefreshTask?.cancel()
                    self.searchIndexRefreshTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !Task.isCancelled, let self else { return }
                        self.restartCurrentMeetingSearch()
                    }
                }
            }
        )
    }

    package func refreshUnprocessedRecordings() async {
        guard let dbQueue, let workspaceId = currentWorkspace?.id else {
            unprocessedRecordingItems = []
            unprocessedRecordingsError = nil
            isLoadingUnprocessedRecordings = false
            return
        }
        unprocessedRecordingsRefreshGeneration &+= 1
        let generation = unprocessedRecordingsRefreshGeneration
        isLoadingUnprocessedRecordings = true
        do {
            let items = try await BackupService(dbQueue: dbQueue).preflightItems(workspaceId: workspaceId)
            guard isCurrentUnprocessedRecordingsRefresh(generation, workspaceId: workspaceId) else { return }
            unprocessedRecordingItems = items
            unprocessedRecordingsError = nil
            isLoadingUnprocessedRecordings = false
        } catch {
            guard isCurrentUnprocessedRecordingsRefresh(generation, workspaceId: workspaceId) else { return }
            unprocessedRecordingsError = error.localizedDescription
            isLoadingUnprocessedRecordings = false
        }
    }

    private func isCurrentUnprocessedRecordingsRefresh(_ generation: UInt64, workspaceId: UUID) -> Bool {
        generation == unprocessedRecordingsRefreshGeneration && currentWorkspace?.id == workspaceId
    }

    package func discardUnprocessedRecording(_ item: BackupPreflightItem) async {
        guard let dbQueue, let workspaceId = currentWorkspace?.id, item.workspaceId == workspaceId else { return }
        let contextGeneration = unprocessedRecordingsContextGeneration
        unprocessedRecordingsError = nil
        do {
            _ = try await unprocessedRecordingDiscarder(dbQueue, item.sessionId, item.workspaceId)
            guard isCurrentUnprocessedRecordingsContext(contextGeneration, workspaceId: workspaceId) else { return }
            await refreshUnprocessedRecordings()
        } catch {
            guard isCurrentUnprocessedRecordingsContext(contextGeneration, workspaceId: workspaceId) else { return }
            unprocessedRecordingsError = error.localizedDescription
        }
    }

    private func isCurrentUnprocessedRecordingsContext(_ generation: UInt64, workspaceId: UUID) -> Bool {
        generation == unprocessedRecordingsContextGeneration && currentWorkspace?.id == workspaceId
    }

    // MARK: - Selection

    package func selectMeeting(_ id: UUID) {
        selectedMeetingIds = [id]
    }

    package func clearMeetingSelection() {
        if !selectedMeetingIds.isEmpty {
            selectedMeetingIds.removeAll()
        }
    }

    package func selectInstruction(_ id: UUID?) {
        guard let id else {
            selectedInstruction = nil
            return
        }
        selectedInstruction = allInstructions.first(where: { $0.id == id })
    }

    private func stopWorkspaceObservations() {
        summaryExportFileWatcher?.stopMonitoring()
        projectObservation?.cancel()
        workspaceObservation?.cancel()
        searchIndexObservation?.cancel()
        searchIndexRefreshTask?.cancel()
        meetingListObservation?.cancel()
        additionalMeetingRowsObservation?.cancel()
        selectedMeetingObservation?.cancel()
        meetingReferencesObservation?.cancel()
        projectMeetingObservation?.cancel()
        meetingSearchTask?.cancel()
        meetingPageLoadTask?.cancel()
        projectMeetingLoadTasks.values.forEach { $0.cancel() }
        projectMeetingLoadTasks.removeAll()
        allTagsObservation?.cancel()
        allProjectsObservation?.cancel()
        projectCatalogObservationTracker.invalidate()
        instructionsObservation?.cancel()
        fileWatcher?.stopMonitoring()
        if let workspaceChangeObserver {
            DistributedNotificationCenter.default().removeObserver(workspaceChangeObserver)
            self.workspaceChangeObserver = nil
        }
    }

    private func resetWorkspaceProjections() {
        summaryExportFileWatcher = nil
        fileWatcher = nil
        searchIndexRevision = 0
        hasObservedSearchIndexRevision = false
        flatProjects.removeAll()
        areSearchProjectsLoaded = false
        meetingSidebarItems.removeAll()
        meetingSidebarGroups.removeAll()
        isMeetingListLoaded = false
        isMeetingListLoadingMore = false
        meetingListLoadError = nil
        hasMoreMeetings = false
        meetingSearchCriteria = MeetingSearchCriteria()
        meetingSearchItems.removeAll()
        meetingSearchGroups.removeAll()
        isMeetingSearchLoaded = true
        isMeetingSearchLoadingMore = false
        meetingSearchLoadError = nil
        hasMoreMeetingSearchResults = false
        isMeetingListLimited = false
        isMeetingSearchLimited = false
        projectMeetingItemsByKey.removeAll()
        projectMeetingHasMoreByKey.removeAll()
        projectMeetingLoadingKeys.removeAll()
        projectMeetingLoadErrors.removeAll()
        projectMeetingLimitedKeys.removeAll()
        isProjectMeetingProjectionLoaded = false
        isProjectMeetingProjectionLimited = false
        projectMeetingProjectionLoadError = nil
        projectMeetingUnassignedCount = 0
        selectedMeetingDetail = nil
        selectedMeetingDetailLoadError = nil
        meetingReferences.removeAll()
        isMeetingCatalogLoaded = false
    }

    private func resetWorkspaceCursorsAndSelection() {
        meetingListCursor = nil
        meetingSearchCursor = nil
        activeMeetingSearchRankingPolicy = nil
        meetingInitialPageIDs.removeAll()
        isMeetingCatalogRequested = false
        meetingListObservationGeneration &+= 1
        additionalMeetingRowsObservationGeneration &+= 1
        meetingSearchObservationGeneration &+= 1
        meetingPageLoadGeneration &+= 1
        selectedMeetingObservationGeneration &+= 1
        meetingReferencesObservationGeneration &+= 1
        projectMeetingObservationGeneration &+= 1
        projectMeetingLoadGenerations.removeAll()
        projectObservationGeneration &+= 1
        tagObservationGeneration &+= 1
        unprocessedRecordingsContextGeneration &+= 1
        unprocessedRecordingsRefreshGeneration &+= 1
        allProjectItems.removeAll()
        isProjectCatalogLoaded = false
        projectCatalogLoadFailed = false
        allInstructions.removeAll()
        allTags.removeAll()
        areSearchTagsLoaded = false
        allAvailableTags.removeAll()
        selectedInstruction = nil
        unprocessedRecordingItems.removeAll()
        unprocessedRecordingsError = nil
        isLoadingUnprocessedRecordings = false
        clearMeetingSelection()
    }

}
