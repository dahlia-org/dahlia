import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation

let meetingDetailLogger = AppLogger(category: "MeetingDetailStore")

@MainActor
@Observable
package final class MeetingDetailStore {
    package var summaryHistory: SummaryHistoryStore? { documentDatabaseQueue.map { SummaryHistoryStore(database: $0) } }

    package var canvasPresentation: MeetingCanvasPresentationStore? { documentDatabaseQueue.map { MeetingCanvasPresentationStore(database: $0) } }
    package var artifactPresentation: ArtifactPresentationStore? { documentDatabaseQueue.map { ArtifactPresentationStore(database: $0) } }

    package struct Context {
        package var isListening = false
        package var isRecordingStartPending = false
        package var isFinalizingRecording = false
        package var isStartingRecording = false
        package var recordingMeetingId: UUID?
        package var recordingContext: RecordingContext?

        package init(
            isListening: Bool = false,
            isRecordingStartPending: Bool = false,
            isFinalizingRecording: Bool = false,
            isStartingRecording: Bool = false,
            recordingMeetingId: UUID? = nil,
            recordingContext: RecordingContext? = nil
        ) {
            self.isListening = isListening
            self.isRecordingStartPending = isRecordingStartPending
            self.isFinalizingRecording = isFinalizingRecording
            self.isStartingRecording = isStartingRecording
            self.recordingMeetingId = recordingMeetingId
            self.recordingContext = recordingContext
        }
    }

    package struct Actions {
        package var reportError: @MainActor (String?, UUID?) -> Void
        package var saveRecordingContext: @MainActor () -> Void
        package var clearRecordingContext: @MainActor () -> Void
        package var updateRecordingWorkspace: @MainActor (URL?) -> Void

        package init(
            reportError: @escaping @MainActor (String?, UUID?) -> Void,
            saveRecordingContext: @escaping @MainActor () -> Void,
            clearRecordingContext: @escaping @MainActor () -> Void,
            updateRecordingWorkspace: @escaping @MainActor (URL?) -> Void
        ) {
            self.reportError = reportError
            self.saveRecordingContext = saveRecordingContext
            self.clearRecordingContext = clearRecordingContext
            self.updateRecordingWorkspace = updateRecordingWorkspace
        }
    }

    let settings: AppSettings
    package let notes: MeetingNotesStore
    package let summaries: SummaryWorkflowStore
    package let screenshotCapture: ScreenshotCaptureStore
    package let batch: BatchTranscriptionStore
    let context: @MainActor () -> Context
    let actions: Actions

    package init(
        settings: AppSettings,
        notes: MeetingNotesStore,
        summaries: SummaryWorkflowStore,
        screenshotCapture: ScreenshotCaptureStore,
        batch: BatchTranscriptionStore,
        context: @escaping @MainActor () -> Context,
        actions: Actions
    ) {
        self.settings = settings
        self.notes = notes
        self.summaries = summaries
        self.screenshotCapture = screenshotCapture
        self.batch = batch
        self.context = context
        self.actions = actions
    }

    var isListening: Bool { context().isListening }
    var isRecordingStartPending: Bool { context().isRecordingStartPending }
    var isFinalizingRecording: Bool { context().isFinalizingRecording }
    var canChangeDisplayedMeeting: Bool { !isRecordingStartPending && !isFinalizingRecording }
    var recordingMeetingId: UUID? { context().recordingMeetingId }
    private var recordingContext: RecordingContext? { context().recordingContext }
    func setErrorMessage(_ message: String?, meetingId: UUID?) { actions.reportError(message, meetingId) }

    package var store = TranscriptStore()

    package var currentMeetingId: UUID?

    package var currentProjectURL: URL?

    package var currentProjectId: UUID?

    package var currentProjectName: String?

    package var currentWorkspaceURL: URL?

    package let meetingEdits = MeetingEditQueue()

    package var draftMeeting: DraftMeeting?

    package var pendingDraftMaterializations: [DraftMeetingMaterialization] = []

    package var currentMeetingHasTranscriptSegments: Bool {
        get { store.hasConfirmedSegments }
        set { store.hasConfirmedSegments = newValue }
    }

    package var hasDraftMeeting: Bool {
        draftMeeting != nil
    }

    package var draftMeetingTitle: String {
        let trimmed = draftMeeting?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? L10n.newMeeting : trimmed
    }

    package var isViewingHistory: Bool {
        !isListening && currentMeetingId != nil
    }

    package var documentDatabaseQueue: AppDataStore? { currentDbQueue }

    package var documentPersistence: DocumentPersistence?

    package var currentDbQueue: AppDataStore? {
        didSet {
            guard currentDbQueue !== oldValue else { return }
            documentPersistence = currentDbQueue.map {
                DocumentPersistence(
                    dbQueue: $0,
                    coreScriptURL: Bundle.appModule.url(forResource: "document-core", withExtension: "global.js")
                )
            }
        }
    }

    package var meetingLoadTask: Task<Void, Never>?

    package var meetingLoadGeneration: UInt64 = 0

    package func clearCurrentMeeting() {
        guard canChangeDisplayedMeeting else { return }
        if context().isStartingRecording { return }
        meetingLoadTask?.cancel()
        meetingLoadGeneration &+= 1

        if isListening {
            actions.saveRecordingContext()
            saveNoteImmediately()
            store = TranscriptStore()
            screenshotCapture.screenshotStore.clear()
            notes.reset()
            summaries.resetSummaryState()
        } else {
            resetMeetingState()
        }
        currentMeetingId = nil
        currentProjectURL = nil
        currentProjectId = nil
        currentProjectName = nil
        currentWorkspaceURL = nil
        draftMeeting = nil
        batch.batchTranscriptionState = nil
        batch.retranscribableBatchSessionIds = []
    }

    package func clearCurrentMeetingForProjectNavigation() {
        guard !hasDraftMeeting else { return }
        clearCurrentMeeting()
    }

    package func returnToRecordingMeeting() {
        guard let ctx = recordingContext else { return }
        meetingLoadTask?.cancel()
        meetingLoadGeneration &+= 1
        saveNoteImmediately()

        // コンテキストを先に復元（store 代入時の objectWillChange で SwiftUI が再評価する際に
        // currentMeetingId 等が正しい値を返すようにする）
        currentMeetingId = ctx.meetingId
        currentProjectURL = ctx.projectURL
        currentProjectId = ctx.projectId
        currentProjectName = ctx.projectName
        currentWorkspaceURL = ctx.workspaceURL
        currentDbQueue = ctx.dbQueue
        replaceVisibleScreenshots(meetingID: ctx.meetingId, records: [])
        batch.batchTranscriptionState = ctx.batchTranscriptionState
        batch.retranscribableBatchSessionIds = []
        draftMeeting = nil

        store = ctx.store
        actions.clearRecordingContext()

        reloadMeetingDetail()
    }

    package func reloadMeetingDetail() {
        guard let meetingId = currentMeetingId,
              let dbQueue = currentDbQueue else { return }
        let workspaceURL = currentWorkspaceURL
        meetingLoadTask?.cancel()
        meetingLoadGeneration &+= 1
        let generation = meetingLoadGeneration
        let projectionGeneration = summaries.summaryProjectionGeneration
        meetingLoadTask = Task { [weak self, meetingId, dbQueue, workspaceURL] in
            guard let self else { return }
            await meetingEdits.waitForAcceptedEdits()
            let loaded: LoadedMeetingData
            do {
                loaded = try await Self.fetchLoadedMeetingData(
                    meetingId: meetingId,
                    dbQueue: dbQueue,
                    workspaceURL: workspaceURL
                )
            } catch {
                return
            }
            guard !Task.isCancelled,
                  self.meetingLoadGeneration == generation,
                  self.currentMeetingId == meetingId else { return }
            self.applyLoadedDetail(
                loaded,
                expectedProjectionGeneration: projectionGeneration
            )
        }
    }

    package func applyLoadedSummary(_ loaded: LoadedMeetingData, expectedProjectionGeneration: UInt64) {
        summaries.applyLoaded(
            document: loaded.summaryDocument, googleFileID: loaded.googleFileId, exportURL: loaded.lastSummaryURL,
            expectedGeneration: expectedProjectionGeneration
        )
    }

    package func applyLoadedDetail(
        _ loaded: LoadedMeetingData,
        expectedProjectionGeneration: UInt64
    ) {
        currentMeetingHasTranscriptSegments = loaded.hasTranscriptSegments
        replaceVisibleScreenshots(meetingID: currentMeetingId, records: loaded.screenshots)
        applyLoadedSummary(loaded, expectedProjectionGeneration: expectedProjectionGeneration)
        let retainedNote = currentMeetingId.flatMap { meetingEdits.retainedNote(for: $0) }
        let visibleNote = retainedNote ?? loaded.note
        notes.load(visible: visibleNote, saved: loaded.note)
        let restoredBatchTranscriptionState = loaded.recordingSessionRecords
            .reversed()
            .compactMap { BatchTranscriptionState.derive(from: $0) }
            .first(where: \.blocksSummaryGeneration)
        batch.batchTranscriptionState = restoredBatchTranscriptionState
        batch.retranscribableBatchSessionIds = BatchTranscriptionReadStore.retryableBatchSessionIds(
            state: restoredBatchTranscriptionState,
            sessions: loaded.recordingSessionRecords,
            eligibleSessionIds: loaded.eligibleBatchAudioSessionIds
        )
        notes.beginAutoSave()

        guard let coordinator = batch.batchTranscriptionCoordinator,
              let visibleState = batch.batchTranscriptionState else { return }
        Task {
            guard let restoredState = await coordinator.runningState(sessionId: visibleState.sessionId),
                  batch.batchTranscriptionState?.sessionId == visibleState.sessionId else { return }
            batch.batchTranscriptionState = batch.batchTranscriptionState?
                .preferringMoreAdvancedRunningProgress(over: restoredState) ?? restoredState
        }
    }

    package func replaceVisibleScreenshots(
        meetingID: UUID?,
        records: [MeetingScreenshotRecord]
    ) {
        guard let meetingID else {
            screenshotCapture.screenshotStore.clear()
            return
        }
        screenshotCapture.screenshotStore.replace(meetingID: meetingID, records: records)
    }

    package func resetMeetingState() {
        saveNoteImmediately()
        meetingLoadTask?.cancel()
        meetingLoadGeneration &+= 1
        store.clear()
        screenshotCapture.screenshotStore.clear()
        notes.reset()
        summaries.resetSummaryState()
        draftMeeting = nil
        batch.batchTranscriptionState = nil
        batch.retranscribableBatchSessionIds = []
    }

    package func setMeetingContext(
        id: UUID,
        dbQueue: AppDataStore,
        projectURL: URL?,
        projectId: UUID?,
        projectName: String?,
        workspaceURL: URL?
    ) {
        currentMeetingId = id
        currentProjectURL = projectURL
        currentProjectId = projectId
        currentProjectName = projectName
        currentWorkspaceURL = workspaceURL
        currentDbQueue = dbQueue
        screenshotCapture.screenshotStore.replace(meetingID: id, records: [])
        draftMeeting = nil
        summaries.resetSummaryState()
        notes.beginAutoSave()
    }

    package nonisolated static func projectContext(
        projectId: UUID?,
        dbQueue: AppDataStore,
        workspaceURL: URL?
    ) -> (url: URL?, name: String)? {
        guard let projectId,
              let project = try? MeetingReadStore(database: dbQueue).resolvedProject(projectId: projectId) else { return nil }

        return (workspaceURL?.appending(path: project.path, directoryHint: .isDirectory), project.path)
    }

    package func setExplicitProjectContext(projectURL: URL?, projectId: UUID?, projectName: String?) {
        currentProjectURL = projectURL
        currentProjectId = projectId
        currentProjectName = projectName
        draftMeeting?.projectURL = projectURL
        draftMeeting?.projectId = projectId
        draftMeeting?.projectName = projectName
        draftMeeting?.allowsCalendarSeriesProjectInheritance = false
    }

    package func updateWorkspaceExportFolder(_ workspaceURL: URL?) {
        currentWorkspaceURL = workspaceURL
        currentProjectURL = currentProjectName.flatMap {
            workspaceURL?.appending(path: $0, directoryHint: .isDirectory)
        }
        draftMeeting?.projectURL = currentProjectURL
        actions.updateRecordingWorkspace(workspaceURL)
    }

    package var selectedProjectName: String? {
        currentProjectName ?? currentProjectURL?.lastPathComponent
    }

    package func saveNote(text: String) {
        guard let edit = makeMeetingEdit(text: text) else { return }
        meetingEdits.submit(edit)
    }

    package func saveNoteImmediately() {
        let accepted = (currentMeetingId ?? draftMeeting?.id).flatMap { meetingEdits.acceptedNote(for: $0) }
        notes.flush(accepted: accepted)
    }

    package func assignCurrentMeetingProject(_ projectId: UUID?) -> String? {
        guard let meetingId = currentMeetingId,
              let dbQueue = currentDbQueue else {
            return L10n.meetingUnavailable
        }

        do {
            let repository = MeetingRepository(dbQueue: dbQueue)
            guard let meeting = try repository.fetchMeeting(id: meetingId),
                  let workspace = try repository.fetchAllWorkspaces().first(where: { $0.id == meeting.workspaceId }) else {
                return L10n.meetingUnavailable
            }
            guard meeting.projectId != projectId else { return nil }

            try ProjectWorkspaceService(repository: repository, workspace: workspace)
                .moveMeeting(id: meeting.id, toProjectId: projectId)
            let project = try projectId.flatMap(repository.fetchProject(id:))
            setExplicitProjectContext(
                projectURL: project.flatMap { project in
                    workspace.url?.appending(path: project.path, directoryHint: .isDirectory)
                },
                projectId: projectId,
                projectName: project?.path
            )
            return nil
        } catch {
            return error.localizedDescription
        }
    }

}
