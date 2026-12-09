import DahliaDomain
import DahliaFoundation
import Foundation

/// メインウィンドウ、メニューバー、ツールバーから共通利用する録音開始ロジック。
@MainActor
package final class MeetingLaunchCoordinator {
    var detectedMeetingTask: Task<Void, Never>?
    let openMainWindow: @MainActor () -> Void
    let isAppReady: @MainActor () -> Bool
    let viewModel: RecordingStore
    let sidebarViewModel: SidebarViewModel
    let mainWindowNavigation: MainWindowNavigation
    private let notifyRecordingDidStart: @MainActor () -> Void
    private let notifyRecordingDidStop: @MainActor () -> Void
    private let meetingLinkOpener: MeetingLinkOpener

    package init(
        viewModel: RecordingStore,
        sidebarViewModel: SidebarViewModel,
        mainWindowNavigation: MainWindowNavigation,
        onRecordingDidStart: @escaping @MainActor () -> Void,
        onRecordingDidStop: @escaping @MainActor () -> Void,
        meetingLinkOpener: MeetingLinkOpener = MeetingLinkOpener(),
        openMainWindow: @escaping @MainActor () -> Void = {},
        isAppReady: @escaping @MainActor () -> Bool = { true }
    ) {
        self.openMainWindow = openMainWindow
        self.isAppReady = isAppReady
        self.viewModel = viewModel
        self.sidebarViewModel = sidebarViewModel
        self.mainWindowNavigation = mainWindowNavigation
        self.notifyRecordingDidStart = onRecordingDidStart
        self.notifyRecordingDidStop = onRecordingDidStop
        self.meetingLinkOpener = meetingLinkOpener
    }

    package var canStartNewMeeting: Bool {
        isAppReady() && viewModel.canBeginRecording
            && sidebarViewModel.dbQueue != nil
            && sidebarViewModel.currentWorkspace != nil
    }

    package func startNewMeeting() {
        startNewMeeting(opensMainWindowOnFailure: true)
    }

    package func startQuickRecording() {
        startNewMeeting(
            opensMainWindowOnFailure: true,
            initialMeetingName: QuickRecordingMeetingTitle.make(at: .now),
            usesDraftMeeting: false,
            recordingTrigger: .quick
        )
    }

    private func startNewMeeting(
        opensMainWindowOnFailure: Bool,
        initialMeetingName: String = "",
        usesDraftMeeting: Bool = true,
        recordingTrigger: UsageTelemetryEvent.RecordingTrigger? = nil
    ) {
        mainWindowNavigation.showMeetings()
        guard canStartNewMeeting,
              let dbQueue = sidebarViewModel.dbQueue,
              let workspace = sidebarViewModel.currentWorkspace else {
            openMainWindowOnFailure(if: opensMainWindowOnFailure)
            return
        }

        let shouldUseDraftMeeting = usesDraftMeeting && viewModel.details.hasDraftMeeting
        let preservesDraftUntilStart = !usesDraftMeeting && viewModel.details.hasDraftMeeting
        let projectURL = shouldUseDraftMeeting ? viewModel.details.currentProjectURL : nil
        let projectId = shouldUseDraftMeeting ? viewModel.details.currentProjectId : nil
        let projectName = shouldUseDraftMeeting ? viewModel.details.currentProjectName : nil

        if !shouldUseDraftMeeting, !preservesDraftUntilStart {
            viewModel.details.clearCurrentMeeting()
            sidebarViewModel.clearMeetingSelection()
        }
        guard let reservation = viewModel.reserveRecordingStart() else {
            openMainWindowOnFailure(if: opensMainWindowOnFailure)
            return
        }

        Task {
            await viewModel.startListening(
                dbQueue: dbQueue,
                projectURL: projectURL,
                workspaceId: workspace.id,
                projectId: projectId,
                projectName: projectName,
                workspaceURL: workspace.url,
                initialMeetingName: initialMeetingName,
                usesDraftMeeting: usesDraftMeeting,
                recordingTrigger: recordingTrigger,
                reservation: reservation
            )
            recordingDidStart()
            if let newMeetingId = viewModel.details.currentMeetingId {
                sidebarViewModel.selectMeeting(newMeetingId)
            }
        }
    }

    package func createDraftMeeting() {
        createDraftMeeting(project: nil)
    }

    package func createDraftMeeting(in project: ProjectOverviewItem) {
        createDraftMeeting(project: project)
    }

    private func createDraftMeeting(project: ProjectOverviewItem?) {
        guard isAppReady(), sidebarViewModel.canEditCurrentWorkspace,
              !viewModel.isRecordingStartPending,
              !viewModel.isFinalizingRecording else { return }
        mainWindowNavigation.showMeetings()
        guard let dbQueue = sidebarViewModel.dbQueue,
              let workspace = sidebarViewModel.currentWorkspace else {
            openMainWindow()
            return
        }

        sidebarViewModel.clearMeetingSelection()
        viewModel.details.beginDraftMeeting(
            dbQueue: dbQueue,
            projectURL: project.flatMap { project in
                workspace.url?.appending(path: project.projectName, directoryHint: .isDirectory)
            },
            projectId: project?.projectId,
            projectName: project?.projectName,
            workspaceURL: workspace.url
        )
        recordDraftNavigation()
    }

    package func createEmptyMeeting() {
        Task {
            mainWindowNavigation.showMeetings()
            guard isAppReady(), sidebarViewModel.canEditCurrentWorkspace else { return }
            guard let dbQueue = sidebarViewModel.dbQueue,
                  let workspace = sidebarViewModel.currentWorkspace else {
                openMainWindow()
                return
            }

            guard let meetingId = await viewModel.details.createEmptyMeeting(
                dbQueue: dbQueue,
                projectURL: nil,
                workspaceId: workspace.id,
                projectId: nil,
                name: "",
                projectName: nil,
                workspaceURL: workspace.url
            ) else { return }
            sidebarViewModel.selectMeeting(meetingId)

        }
    }

    package func openCalendarEvent(_ event: CalendarEvent) {
        guard viewModel.canChangeDisplayedMeeting else { return }
        mainWindowNavigation.openMeetings()
        guard isAppReady(), let dbQueue = sidebarViewModel.dbQueue,
              let workspace = sidebarViewModel.currentWorkspace else { return }

        let repository = MeetingRepository(dbQueue: dbQueue)
        do {
            if let existingMeetingId = try repository.resolveMeetingIdForCalendarEvent(
                event,
                workspaceId: workspace.id
            ) {
                sidebarViewModel.selectMeeting(existingMeetingId)
                return
            }
        } catch {
            viewModel.setErrorMessage(error.localizedDescription, meetingId: nil)
            FeatureErrorReporter.capture(error, context: ["source": "calendarEventSelection"])
            return
        }

        guard sidebarViewModel.canEditCurrentWorkspace, !viewModel.isListening else { return }

        sidebarViewModel.clearMeetingSelection()
        viewModel.details.beginDraftMeeting(
            from: event,
            dbQueue: dbQueue,
            workspaceURL: workspace.url
        )
        recordDraftNavigation()
    }

    package func joinCalendarEventAndStartRecording(_ event: CalendarEvent) {
        openMeetingLink(for: event) { _ = startRecording(forCalendarEvent: event) }
    }

    package func openMeetingLink(for event: CalendarEvent) {
        guard let conferenceURI = event.conferenceURI else { return }
        meetingLinkOpener.open(conferenceURI)
    }

    /// 会議リンクを開いて `startRecording` を実行する。
    /// その呼び出しで録音が始まった場合だけ、開いたウィンドウをスクリーンショット取得対象に選ぶ。
    package func openMeetingLink(for event: CalendarEvent, andStartRecording startRecording: () -> Void) {
        let titlesBeforeOpening = viewModel.screenshotCapture.windowTitlesBeforeOpeningMeetingLink()
        let opening = event.conferenceURI.map { conferenceURI in
            Task {
                _ = await titlesBeforeOpening?.value
                return await meetingLinkOpener.open(conferenceURI).value
            }
        }
        let couldBeginRecording = viewModel.canBeginRecording
        startRecording()
        if let opening, let titlesBeforeOpening, couldBeginRecording,
           viewModel.isRecordingStartPending || viewModel.isListening {
            viewModel.screenshotCapture.selectScreenshotWindow(openedBy: opening, titlesBeforeOpening: titlesBeforeOpening)
        }
    }

    package func startAutomaticRecording(forCalendarEvent event: CalendarEvent) {
        mainWindowNavigation.openMeetingsWithoutActivation()
        startRecording(
            forCalendarEvent: event,
            opensMainWindowOnFailure: false,
            recordingTrigger: .scheduled
        )
    }

    @discardableResult
    package func startRecording(appendingTo meetingId: UUID) -> Bool {
        startRecording(
            appendingTo: meetingId,
            opensMainWindowOnFailure: true
        )
    }

    @discardableResult
    private func startRecording(
        appendingTo meetingId: UUID,
        opensMainWindowOnFailure: Bool,
        recordingTrigger: UsageTelemetryEvent.RecordingTrigger? = nil
    ) -> Bool {
        mainWindowNavigation.showMeetings()
        guard canStartNewMeeting,
              let dbQueue = sidebarViewModel.dbQueue,
              let workspace = sidebarViewModel.currentWorkspace else {
            openMainWindowOnFailure(if: opensMainWindowOnFailure)
            return false
        }

        let item: MeetingSidebarItem
        do {
            guard let fetchedItem = try MeetingReadStore(database: dbQueue).sidebarItem(id: meetingId, workspaceID: workspace.id) else {
                openMainWindowOnFailure(if: opensMainWindowOnFailure)
                return false
            }
            item = fetchedItem
        } catch {
            viewModel.setErrorMessage(error.localizedDescription, meetingId: meetingId)
            FeatureErrorReporter.capture(error, context: ["source": "recordingAppendTarget"])
            openMainWindowOnFailure(if: opensMainWindowOnFailure)
            return false
        }

        guard let reservation = viewModel.reserveRecordingStart() else { return false }

        Task {
            await viewModel.startListening(
                dbQueue: dbQueue,
                projectURL: item.projectName.flatMap { sidebarViewModel.projectURL(for: $0) },
                workspaceId: workspace.id,
                projectId: item.projectId,
                projectName: item.projectName,
                workspaceURL: workspace.url,
                recordingTrigger: recordingTrigger,
                appendingTo: meetingId,
                reservation: reservation
            )
            recordingDidStart()
            sidebarViewModel.selectMeeting(meetingId)
        }
        return true
    }

    package func stopRecording() {
        notifyRecordingDidStop()
        viewModel.stopListening()
    }

    package func recordingDidStart() {
        guard viewModel.isListening else { return }
        notifyRecordingDidStart()
    }

    @discardableResult
    private func startRecording(
        forCalendarEvent event: CalendarEvent,
        opensMainWindowOnFailure: Bool = true,
        recordingTrigger: UsageTelemetryEvent.RecordingTrigger? = nil
    ) -> Bool {
        mainWindowNavigation.showMeetings()
        guard canStartNewMeeting,
              let dbQueue = sidebarViewModel.dbQueue,
              let workspace = sidebarViewModel.currentWorkspace else {
            openMainWindowOnFailure(if: opensMainWindowOnFailure)
            return false
        }

        let repository = MeetingRepository(dbQueue: dbQueue)
        do {
            if let existingMeetingId = try repository.resolveMeetingIdForCalendarEvent(
                event,
                workspaceId: workspace.id
            ) {
                sidebarViewModel.selectMeeting(existingMeetingId)
                return startRecording(
                    appendingTo: existingMeetingId,
                    opensMainWindowOnFailure: opensMainWindowOnFailure,
                    recordingTrigger: recordingTrigger
                )
            }
        } catch {
            viewModel.setErrorMessage(error.localizedDescription, meetingId: nil)
            FeatureErrorReporter.capture(error, context: ["source": "calendarEventRecording"])
            return false
        }

        sidebarViewModel.clearMeetingSelection()
        viewModel.details.beginDraftMeeting(
            from: event,
            dbQueue: dbQueue,
            workspaceURL: workspace.url
        )
        startNewMeeting(
            opensMainWindowOnFailure: opensMainWindowOnFailure,
            recordingTrigger: recordingTrigger
        )
        return true
    }

    func meetingContext(
        for meetingId: UUID,
        in db: AppDatabaseManager,
        workspace: WorkspaceRecord
    ) async throws -> (projectURL: URL?, projectId: UUID?, projectName: String?) {
        let context = try await MeetingReadStore(database: db.dataStore).fetchSummaryContext(meetingID: meetingId)
        guard let meeting = context.meeting, meeting.workspaceId == workspace.id else { throw CocoaError(.fileNoSuchFile) }
        let project = context.project
        let projectURL = project.flatMap { workspace.url?.appending(path: $0.path, directoryHint: .isDirectory) }
        return (projectURL, project?.id, project?.path)
    }
}
