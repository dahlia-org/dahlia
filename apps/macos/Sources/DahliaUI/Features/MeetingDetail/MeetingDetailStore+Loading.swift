import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation

package extension MeetingDetailStore {
    func reloadCurrentMeetingAfterBatchCompletion(meetingId: UUID) async {
        guard let dbQueue = currentDbQueue,
              currentMeetingId == meetingId else { return }
        let workspaceURL = currentWorkspaceURL
        let projectionGeneration = summaries.summaryProjectionGeneration
        do {
            let loaded = try await Self.fetchLoadedMeetingData(
                meetingId: meetingId,
                dbQueue: dbQueue,
                workspaceURL: workspaceURL
            )
            guard currentMeetingId == meetingId,
                  batch.canReloadMeetingAfterBatchCompletion(meetingId) else { return }
            store.recordingStartTime = loaded.recordingStartedAt
            store.loadRecordingSessions(loaded.recordingSessions)
            store.configurePaging(
                meetingId: meetingId,
                loader: TranscriptPageLoader(dbQueue: dbQueue),
                initialPage: loaded.initialTranscriptPage
            )
            applyLoadedDetail(loaded, expectedProjectionGeneration: projectionGeneration)
        } catch {
            setErrorMessage(error.localizedDescription, meetingId: meetingId)
        }
    }

    struct LoadedMeetingData {
        package let projectId: UUID?
        package let projectContext: (url: URL?, name: String)?
        package let recordingStartedAt: Date?
        package let recordingSessionRecords: [RecordingSessionRecord]
        package let recordingSessions: [RecordingSessionTimeline]
        package let initialTranscriptPage: TranscriptWindow
        package let hasTranscriptSegments: Bool
        package let screenshots: [MeetingScreenshotRecord]
        package let summaryDocument: SummaryDocument?
        package let googleFileId: String?
        package let lastSummaryURL: URL?
        package let note: MeetingNoteRecord?
        package let eligibleBatchAudioSessionIds: [UUID]

        package init(
            projectId: UUID? = nil,
            projectContext: (url: URL?, name: String)? = nil,
            recordingStartedAt: Date? = nil,
            recordingSessionRecords: [RecordingSessionRecord],
            recordingSessions: [RecordingSessionTimeline],
            initialTranscriptPage: TranscriptWindow,
            hasTranscriptSegments: Bool,
            screenshots: [MeetingScreenshotRecord],
            summaryDocument: SummaryDocument? = nil,
            googleFileId: String? = nil,
            lastSummaryURL: URL? = nil,
            note: MeetingNoteRecord? = nil,
            eligibleBatchAudioSessionIds: [UUID]
        ) {
            self.projectId = projectId
            self.projectContext = projectContext
            self.recordingStartedAt = recordingStartedAt
            self.recordingSessionRecords = recordingSessionRecords
            self.recordingSessions = recordingSessions
            self.initialTranscriptPage = initialTranscriptPage
            self.hasTranscriptSegments = hasTranscriptSegments
            self.screenshots = screenshots
            self.summaryDocument = summaryDocument
            self.googleFileId = googleFileId
            self.lastSummaryURL = lastSummaryURL
            self.note = note
            self.eligibleBatchAudioSessionIds = eligibleBatchAudioSessionIds
        }
    }

    @concurrent internal nonisolated static func fetchLoadedMeetingData(
        meetingId: UUID,
        dbQueue: any WriteDatabase,
        workspaceURL: URL?
    ) async throws -> LoadedMeetingData {

        let detail = try MeetingReadStore(database: dbQueue).fetchMeetingDetail(id: meetingId)
        let recordingSessions = detail.recordingSessions.map(RecordingSessionTimeline.init)
        let initialTranscriptPage = try [.ready, .stale, .empty].contains(detail.transcriptContent.state) ? MeetingReadStore(database: dbQueue)
            .fetchTranscriptPage(
                forMeetingId: meetingId,
                direction: .latest,
                limit: TranscriptStore.initialPageSize
            ) : TranscriptWindow(segments: [], hasEarlier: false, hasLater: false)
        let workspaceExport = detail.summaryExports.first(where: { $0.type == .workspace })
        let googleDocsExport = detail.summaryExports.first(where: { $0.type == .googleDocs })

        let lastSummaryURL: URL? = if detail.summary != nil, let workspaceURL {
            SummaryService.findSummaryFile(
                storedRelativePath: workspaceExport?.workspaceRelativePath,
                workspaceURL: workspaceURL
            )
        } else {
            nil
        }

        let eligibleBatchAudioSessionIds = try BatchTranscriptionReadStore.fetchEligibleBatchAudioSessionIds(
            meetingId: meetingId,
            dbQueue: dbQueue
        )

        let hasTranscriptSegments = try await MeetingReadStore(database: dbQueue).hasTranscript(meetingId: meetingId)
        return try LoadedMeetingData(
            projectId: detail.meeting?.projectId,
            projectContext: Self.projectContext(projectId: detail.meeting?.projectId, dbQueue: dbQueue, workspaceURL: workspaceURL),
            recordingStartedAt: detail.meeting?.effectiveRecordingStartedAt,
            recordingSessionRecords: detail.recordingSessions,
            recordingSessions: recordingSessions,
            initialTranscriptPage: initialTranscriptPage,
            hasTranscriptSegments: hasTranscriptSegments,
            screenshots: detail.screenshots,
            summaryDocument: detail.summary?.loadDocument(),
            googleFileId: googleDocsExport?.googleDocumentID,
            lastSummaryURL: lastSummaryURL,
            note: detail.note,
            eligibleBatchAudioSessionIds: eligibleBatchAudioSessionIds
        )
    }

    func loadMeeting(
        _ meetingId: UUID,
        dbQueue: any WriteDatabase,
        projectURL: URL?,
        projectId: UUID?,
        projectName: String? = nil,
        workspaceURL: URL?
    ) {
        guard canChangeDisplayedMeeting else { return }
        if context().isStartingRecording { return }

        // 録音中に録音対象のトランスクリプトを選択した場合はライブ表示に復帰
        if isListening, meetingId == recordingMeetingId {
            returnToRecordingMeeting()
            return
        }

        // 録音中の場合、録音コンテキストをバックアップして表示用ストアを差し替え
        if isListening {
            actions.saveRecordingContext()
            meetingLoadTask?.cancel()
            saveNoteImmediately()
            store = TranscriptStore()
        } else {
            resetMeetingState()
        }
        draftMeeting = nil

        setMeetingContext(
            id: meetingId,
            dbQueue: dbQueue,
            projectURL: projectURL,
            projectId: projectId,
            projectName: projectName,
            workspaceURL: workspaceURL
        )

        let transcriptPageLoader = TranscriptPageLoader(dbQueue: dbQueue)
        store.prepareForMeetingLoading(meetingId: meetingId, loader: transcriptPageLoader)
        startMeetingLoad(
            meetingId: meetingId,
            dbQueue: dbQueue,
            workspaceURL: workspaceURL,
            transcriptPageLoader: transcriptPageLoader
        )
    }

    func retryInitialMeetingLoad() {
        guard store.requiresFullMeetingReload,
              let meetingId = currentMeetingId,
              let dbQueue = currentDbQueue else { return }
        let workspaceURL = currentWorkspaceURL
        let transcriptPageLoader = TranscriptPageLoader(dbQueue: dbQueue)
        store.prepareForMeetingLoading(meetingId: meetingId, loader: transcriptPageLoader)
        startMeetingLoad(
            meetingId: meetingId,
            dbQueue: dbQueue,
            workspaceURL: workspaceURL,
            transcriptPageLoader: transcriptPageLoader
        )
    }

    func startMeetingLoad(
        meetingId: UUID,
        dbQueue: any WriteDatabase,
        workspaceURL: URL?,
        transcriptPageLoader: TranscriptPageLoader
    ) {
        meetingLoadTask?.cancel()
        meetingLoadGeneration &+= 1
        let generation = meetingLoadGeneration
        let projectionGeneration = summaries.summaryProjectionGeneration
        meetingLoadTask = Task { [weak self, meetingId, dbQueue, workspaceURL, transcriptPageLoader] in
            guard let self else { return }

            await meetingEdits.waitForAcceptedEdits()
            let loaded: LoadedMeetingData
            do {
                loaded = try await Self.fetchLoadedMeetingData(
                    meetingId: meetingId,
                    dbQueue: dbQueue,
                    workspaceURL: workspaceURL
                )
            } catch is CancellationError {
                return
            } catch {
                meetingDetailLogger.error("Failed to load meeting")
                FeatureErrorReporter.capture(error, context: ["source": "loadMeeting"])
                if !Task.isCancelled,
                   self.meetingLoadGeneration == generation,
                   self.currentMeetingId == meetingId {
                    self.store.failInitialMeetingLoad(error)
                }
                return
            }

            guard !Task.isCancelled,
                  self.meetingLoadGeneration == generation,
                  self.currentMeetingId == meetingId else { return }

            self.store.recordingStartTime = loaded.recordingStartedAt
            self.store.loadRecordingSessions(loaded.recordingSessions)
            self.store.configurePaging(
                meetingId: meetingId,
                loader: transcriptPageLoader,
                initialPage: loaded.initialTranscriptPage
            )
            self.applyLoadedDetail(
                loaded,
                expectedProjectionGeneration: projectionGeneration
            )
            self.summaries.generatePendingBatchSummaryIfReady(meetingId: meetingId)
        }
    }

}
