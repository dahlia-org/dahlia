import AppKit
import DahliaAI
import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import SwiftUI

/// Window content for the prepared service graph; launch itself does not depend on a window's lifetime.
@MainActor
package struct AppPresentation {
    package let runtime: RuntimePresentationScope
    package let calendar: CalendarPresentationScope
    package let recording: RecordingPresentationScope
    package let navigation: NavigationPresentationScope
    private let database: @MainActor () -> AppDatabaseManager?
    private let indexer: @MainActor () -> BackgroundJobWorker?
    package var viewModel: RecordingStore { recording.viewModel }
    private var meetingDetectionService: MeetingDetectionService { recording.meetingDetectionService }
    var appDatabase: AppDatabaseManager? { database() }
    private var searchIndexer: BackgroundJobWorker? { indexer() }
    private let windowState = AppWindowState()
    private var showWorkspacePicker: Bool {
        get { windowState.showWorkspacePicker }
        nonmutating set { windowState.showWorkspacePicker = newValue }
    }

    private var updateController: any AppUpdating { navigation.updater }
    var sidebarViewModel: SidebarViewModel { navigation.sidebarViewModel }
    private var recordingCoordinator: MeetingLaunchCoordinator { recording.recordingCoordinator }
    private var menuBarCalendarViewModel: MenuBarCalendarViewModel { calendar.menuBarCalendarViewModel }
    var chatCoordinator: ChatCoordinator { navigation.chatCoordinator }
    private var workspaceManagementModel: WorkspaceManagementModel { navigation.workspaceManagementModel }
    package var mainWindowNavigation: MainWindowNavigation { navigation.mainWindowNavigation }
    private var startup: AppStartupModel { navigation.startup }
    private var recordingNotificationFeedback: MeetingNotificationFeedback { navigation.recordingNotificationFeedback }

    package init(
        runtime: RuntimePresentationScope,
        calendar: CalendarPresentationScope,
        recording: RecordingPresentationScope,
        navigation: NavigationPresentationScope,
        database: @escaping @MainActor () -> AppDatabaseManager?,
        indexer: @escaping @MainActor () -> BackgroundJobWorker?
    ) {
        self.runtime = runtime
        self.calendar = calendar
        self.recording = recording
        self.navigation = navigation
        self.database = database
        self.indexer = indexer
    }

    package var canCreateMeeting: Bool {
        startup.isReady && !showWorkspacePicker && !mainWindowNavigation.isShowingSettings && sidebarViewModel.canEditCurrentWorkspace
    }

    package func createMeeting() { recordingCoordinator.createEmptyMeeting() }

    package var mainWindow: some View {
        ZStack {
            Group {
                if !startup.isReady {
                    AppStartupView(
                        state: startup.state,
                        onContinue: startup.continueAfterWarning,
                        onQuit: { NSApplication.shared.terminate(nil) }
                    )
                } else if let setupTourMode = mainWindowNavigation.setupTourMode {
                    SetupTourView(
                        mode: setupTourMode, preferences: runtime.settings.preferences,
                        currentWorkspace: runtime.settings.currentWorkspace,
                        workspaceManagementModel: workspaceManagementModel,
                        canComplete: { viewModel.canSwitchWorkspace },
                        onComplete: completeSetupTour
                    )
                } else if showWorkspacePicker {
                    WorkspacePickerView(
                        appDatabase: appDatabase,
                        model: workspaceManagementModel,
                        canSwitchWorkspace: viewModel.canSwitchWorkspace,
                        captionViewModel: viewModel,
                        sidebarViewModel: sidebarViewModel,
                        mainWindowNavigation: mainWindowNavigation,
                        updateController: updateController
                    ) { workspace in
                        openWorkspace(workspace)
                    }
                } else {
                    ContentView(
                        pi: runtime.pi,
                        viewModel: viewModel,
                        updateController: updateController,
                        sidebarViewModel: sidebarViewModel,
                        recordingCoordinator: recordingCoordinator,
                        chatCoordinator: chatCoordinator,
                        mainWindowNavigation: mainWindowNavigation,
                        appDatabase: appDatabase,
                        workspaceManagementModel: workspaceManagementModel,
                        onSelectWorkspace: { workspace in openWorkspace(workspace) }
                    )
                    .environment(chatCoordinator)
                }
            }
            .disabled(mainWindowNavigation.settingsModal != nil || mainWindowNavigation.isShowingHelp)
            .accessibilityHidden(mainWindowNavigation.settingsModal != nil || mainWindowNavigation.isShowingHelp)

            if let settingsModal = mainWindowNavigation.settingsModal {
                SettingsModalContent(destination: settingsModal.destination, onClose: mainWindowNavigation.dismissSettingsModal)
                    .id(settingsModal.id)
            }

            if mainWindowNavigation.isShowingHelp {
                HelpModalView(
                    onClose: mainWindowNavigation.dismissHelp,
                    onOpenSettings: { mainWindowNavigation.openSettings(category: $0) }
                )
            }
        }
        .environment(\.backgroundJobWorker, searchIndexer)
        .modifier(MeetingNotificationFeedbackPresentation(feedback: recordingNotificationFeedback))
        .dahliaModalHost()
        .modifier(DatabricksSignOutPresentation())
        .dahliaAppearance()
        .frame(
            minWidth: MainWindowMetrics.minimumWidth,
            minHeight: MainWindowMetrics.minimumHeight
        )
        .dahliaSimpleWindowStyle()
        .alert(
            L10n.workspaceOperationFailed,
            isPresented: Binding(
                get: { workspaceManagementModel.isShowingError },
                set: { workspaceManagementModel.isShowingError = $0 }
            )
        ) {} message: {
            Text(workspaceManagementModel.errorMessage)
        }
        .sheet(item: Binding(
            get: { viewModel.batch.pendingBatchTranscriptionConfirmation },
            set: { viewModel.batch.pendingBatchTranscriptionConfirmation = $0 }
        )) { confirmation in
            BatchTranscriptionConfirmationView(
                viewModel: viewModel,
                locales: viewModel.batch.batchTranscriptionLocaleOptions(
                    preferredIdentifier: confirmation.suggestedLocaleIdentifier
                ),
                automaticLanguageLocales: viewModel.batch.batchTranscriptionAutomaticLanguageCandidates(
                    snapshot: confirmation.automaticLanguageCandidateSnapshot
                ).locales,
                displayLocale: runtime.settings.appLanguage.locale,
                projects: confirmation.projectSelection.projects,
                initialProjectId: confirmation.projectSelection.selectedProjectId,
                initialErrorMessage: confirmation.projectSelection.errorMessage,
                initialLanguageSelection: confirmation.initialLanguageSelection,
                allowsRecordedLanguageSelection: confirmation.allowsRecordedLanguageSelection,
                initiallyGeneratesSummary: confirmation.initiallyGeneratesSummary,
                summaryGenerationOptions: confirmation.summaryGenerationOptions,
                isRetranscription: confirmation.isRetranscription,
                processingMethod: confirmation.processingMethod,
                onStart: { languageSelection, generatesSummary, summaryOptions, projectId in
                    if let error = await viewModel.batch.assignPendingBatchTranscriptionProject(projectId) {
                        return error
                    }
                    viewModel.batch.confirmBatchTranscription(
                        languageSelection: languageSelection,
                        generatesSummary: generatesSummary,
                        summaryGenerationOptions: summaryOptions
                    )
                    return nil
                },
                onPostpone: viewModel.batch.postponeBatchTranscription
            )
            .interactiveDismissDisabled()
        }
        .onChange(of: hasNoWorkspaces, initial: true) { _, hasNoWorkspaces in
            if hasNoWorkspaces, mainWindowNavigation.setupTourMode == nil {
                mainWindowNavigation.presentInitialSetupTour()
            }
        }
        .modifier(MainWindowOpenWindowRegistrationModifier())
        .environment(mainWindowNavigation)
        .environment(runtime.settings)
        .environment(runtime.workspaceSettings)
        .environment(runtime.tracingSettings)
        .environment(runtime.pi)
        .environment(\.resourceLocator, runtime.pi.runtime.resources)
        .environment(runtime.settings.preferences)
        .environment(calendar.calendarProviders)
        .environment(calendar.macCalendar)
        .environment(calendar.calendarSources)
        .environment(calendar.calendarReservations)
        .environment(recording.liveCanvas)
        .environment(navigation.windowOpener)
        .environment(runtime.googleAccounts)
        .environment(runtime.packageSettings)
        .environment(navigation.helpTimeline)
        .environment(\.screenshotImageLoader, runtime.imageLoader)
        .environment(\.audioProcessActivityMonitor, recording.audioProcessMonitor)
    }

    package var menu: some View {
        MenuBarMenuView(
            viewModel: viewModel,
            recordingCoordinator: recordingCoordinator,
            calendarViewModel: menuBarCalendarViewModel,
            mainWindowNavigation: mainWindowNavigation
        )
        .environment(runtime.settings)
        .environment(runtime.workspaceSettings)
        .environment(runtime.tracingSettings)
        .environment(runtime.pi)
        .environment(\.resourceLocator, runtime.pi.runtime.resources)
        .environment(runtime.settings.preferences)
        .environment(calendar.calendarProviders)
        .environment(calendar.macCalendar)
        .environment(calendar.calendarSources)
        .environment(calendar.calendarReservations)
        .environment(recording.liveCanvas)
        .environment(navigation.windowOpener)
        .environment(runtime.googleAccounts)
        .environment(runtime.packageSettings)
        .environment(navigation.helpTimeline)
        .environment(\.screenshotImageLoader, runtime.imageLoader)
        .environment(\.audioProcessActivityMonitor, recording.audioProcessMonitor)
    }

    package var menuLabel: some View {
        MenuBarLabel(
            viewModel: viewModel,
            calendarViewModel: menuBarCalendarViewModel
        )
        .environment(runtime.settings)
        .environment(runtime.workspaceSettings)
        .environment(runtime.tracingSettings)
        .environment(runtime.pi)
        .environment(\.resourceLocator, runtime.pi.runtime.resources)
        .environment(runtime.settings.preferences)
    }

    private var hasNoWorkspaces: Bool {
        workspaceManagementModel.hasLoadedWorkspaces && workspaceManagementModel.workspaces.isEmpty
    }

    package func finishLaunching() {
        guard let appDatabase else { return }
        configureMeetingDetection(in: appDatabase)
        Task {
            await calendar.calendarSources.refreshEnabledSources(runtime.settings.enabledCalendarSources)
        }
    }

    @discardableResult
    package func openWorkspace(_ workspace: WorkspaceRecord, recordsLastOpened: Bool = true) -> Bool {
        if !showWorkspacePicker, runtime.settings.currentWorkspace?.id == workspace.id {
            runtime.settings.currentWorkspace = workspace
            runtime.workspaceSettings.activate(workspace: workspace)
            return true
        }
        guard viewModel.canSwitchWorkspace, let db = appDatabase else { return false }

        if let url = workspace.url {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        sidebarViewModel.clearMeetingSelection()
        viewModel.details.clearCurrentMeeting()
        mainWindowNavigation.changeWorkspace(to: workspace.id, revealedChatLocation: chatCoordinator.dockedLocation)
        runtime.settings.currentWorkspace = workspace
        runtime.workspaceSettings.activate(workspace: workspace)
        chatCoordinator.activateWorkspace(workspace)
        sidebarViewModel.setAppDatabase(db)
        if recordsLastOpened {
            Task { await workspaceManagementModel.markWorkspaceOpened(workspace) }
        }
        viewModel.prepareAnalyzer()
        showWorkspacePicker = false
        return true
    }

    private func completeSetupTour(_ workspace: WorkspaceRecord) async -> Bool {
        guard openWorkspace(workspace, recordsLastOpened: false),
              await workspaceManagementModel.markWorkspaceOpened(workspace)
        else { return false }
        SetupTourPresentationPolicy.markCompleted(in: runtime.settings.preferences.defaults)
        mainWindowNavigation.completeSetupTour()
        return true
    }

    private func configureMeetingDetection(in db: AppDatabaseManager) {
        meetingDetectionService.isRecording = { [weak viewModel] in
            viewModel?.isRecordingLifecycleBusy ?? false
        }
        meetingDetectionService.isActivelyRecording = { [weak viewModel] in
            viewModel?.isListening ?? false
        }
        meetingDetectionService.onAutomaticRecording = { [weak recordingCoordinator] event in
            recordingCoordinator?.startAutomaticRecording(forCalendarEvent: event)
        }
        meetingDetectionService.onAutomaticRecordingStop = { [weak recordingCoordinator] in
            recordingCoordinator?.stopRecording()
        }
        let recordingCoordinator = recordingCoordinator
        let recordingNotificationFeedback = recordingNotificationFeedback
        let mainWindowNavigation = mainWindowNavigation
        recording.notificationService.configure(
            canHandleResponse: { [weak viewModel] in viewModel?.canChangeDisplayedMeeting ?? false },
            canStartRecording: { [weak viewModel] in viewModel?.canBeginRecording ?? false },
            onRecordingUnavailable: { meeting in
                recordingNotificationFeedback.enqueue(meeting)
                mainWindowNavigation.openMeetings()
            },
            onOpenMeeting: { meeting in
                recordingCoordinator.handleDetectedMeeting(meeting, in: db, startTranscription: false)
            },
            onStartRecording: { meeting in
                recordingCoordinator.handleDetectedMeeting(meeting, in: db, startTranscription: true)
            },
            onJoinMeeting: { [weak recordingCoordinator] meeting in
                guard let event = meeting.calendarEvent else { return }
                recordingCoordinator?.openMeetingLink(for: event)
            },
            onJoinAndStartRecording: { meeting in
                recordingCoordinator.joinAndStartRecording(meeting, in: db)
            }
        )
        meetingDetectionService.start()
    }

}
