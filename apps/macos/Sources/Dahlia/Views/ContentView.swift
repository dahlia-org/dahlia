import DahliaRuntimeSupport
import SwiftUI

/// ミーティング一覧サイドバーと詳細ビューを構成するルートビュー。
struct ContentView: View {
    @ObservedObject var viewModel: CaptionViewModel
    var updateController: AppUpdateController
    var sidebarViewModel: SidebarViewModel
    let recordingCoordinator: RecordingCoordinator
    @Bindable var chatCoordinator: ChatCoordinator
    @Bindable var mainWindowNavigation: MainWindowNavigation
    let appDatabase: AppDatabaseManager?
    var workspaceManagementModel: WorkspaceManagementModel
    var onSelectWorkspace: (WorkspaceRecord) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @State private var isSidebarVisible = true
    @State private var isShowingUnprocessedRecordings = false
    @State private var isShowingChatConfiguration = false
    /// An agent's side panel beside its thread; the user's choice holds while the window is open.
    @State private var isBotPanelVisible = true
    @State private var botPanel = DahliaBotPanelModel()
    @State private var agentNavigationID = UUID()
    @State private var agents = AgentsModel()
    @State private var selectedDetailTab: DetailTab = .summary
    @State private var searchModel = MainSearchModel()
    @State private var projectEditorRequest: ProjectEditorRequest?
    @State private var projectPendingDeletion: ProjectOverviewItem?
    @State private var expandedScreenshot: ExpandedScreenshotPresentation?
    @State private var isSummaryGenerationConfirmationPresented = false

    private var mainContent: some View {
        let isShowingSettings = mainWindowNavigation.isShowingSettings

        return MainChatSplitView(
            width: mainWindowNavigation.chatSidebarWidth,
            contentMinimumWidth: isSidebarVisible || isShowingSettings
                ? MainSidebarLayout.minimumSplitWidth
                : MainSidebarLayout.minimumDetailWidth,
            // The same frame holds the docked chat beside other content, and Dahlia Bot's panel beside its thread.
            isVisible: !isShowingSettings
                && ((shownAgent != nil) ? isBotPanelVisible : chatCoordinator.isDockedVisible && !isShowingFullScreenChat),
            animatesVisibilityChanges: !isShowingFullScreenChat || (shownAgent != nil),
            onWidthChange: mainWindowNavigation.updateChatSidebarWidth
        ) {
            Group {
                MainSidebarSplitView(
                    width: mainWindowNavigation.sidebarWidth,
                    isVisible: isSidebarVisible || isShowingSettings,
                    onWidthChange: mainWindowNavigation.updateSidebarWidth
                ) {
                    MainWindowPaneContent(
                        isShowingSettings: isShowingSettings,
                        settingsBackground: .sidebar
                    ) {
                        MeetingListSidebarView(
                            viewModel: viewModel,
                            updateController: updateController,
                            sidebarViewModel: sidebarViewModel,
                            mainWindowNavigation: mainWindowNavigation,
                            recordingCoordinator: recordingCoordinator,
                            chatCoordinator: chatCoordinator,
                            isShowingUpcomingSchedule: isShowingUpcomingSchedule,
                            onShowUpcomingSchedule: returnToCalendarSchedule,
                            isShowingChat: isShowingDahliaChat,
                            onNewChat: startNewFullScreenChat,
                            onOpenChatThread: openFullScreenChatThread,
                            agents: agents,
                            onOpenBot: { openBotThread($0) },
                            omnigentSessionID: omnigentSessionID,
                            onOpenOmnigentSession: openOmnigentSession,
                            onShowUnprocessedRecordings: showUnprocessedRecordings,
                            onCreateProject: presentProjectCreation,
                            onOpenProject: handleMeetingSidebarProjectAction
                        )
                    } settingsContent: {
                        SettingsSidebarView(
                            selection: $mainWindowNavigation.settingsCategory,
                            onReturnToApp: mainWindowNavigation.dismissSettings
                        )
                    }
                } detail: {
                    MainWindowPaneContent(isShowingSettings: isShowingSettings) {
                        if mainWindowNavigation.section == .projects {
                            ProjectManagementView(
                                sidebarViewModel: sidebarViewModel,
                                captionViewModel: viewModel,
                                recordingCoordinator: recordingCoordinator,
                                mainWindowNavigation: mainWindowNavigation,
                                onCreateProject: presentProjectCreation,
                                onOpenProject: openProjectDetail,
                                onOpenMeeting: openProjectMeeting,
                                onShowProjectCatalog: showProjectCatalog,
                                onShowArtifacts: { showWorkspacePage(.artifacts) },
                                onEditProject: presentProjectEditor,
                                onRequestProjectDeletion: { projectPendingDeletion = $0 }
                            )
                        } else if let omnigentSessionID,
                                  let connectionID = WorkspaceAISettingsModel.shared.omnigentConnectionID {
                            OmnigentSessionView(
                                connectionID: connectionID,
                                sessionID: omnigentSessionID,
                                headerLeadingInset: isSidebarVisible ? 0 : mainWindowNavigation.sidebarWidth
                            )
                            .id("\(connectionID)/\(omnigentSessionID)")
                        } else if isShowingFullScreenChat {
                            ChatSidebarView(
                                coordinator: chatCoordinator,
                                sidebarViewModel: sidebarViewModel,
                                showsHistory: $chatCoordinator.showsHistory,
                                showsConfiguration: $isShowingChatConfiguration,
                                isFullScreen: true,
                                headerLeadingInset: isSidebarVisible ? 0 : mainWindowNavigation.sidebarWidth,
                                onShowFullScreen: nil,
                                onOpenDetachedSession: openDetachedChat,
                                reservesPanelToggle: shownAgent != nil && !isBotPanelVisible,
                                agent: shownAgent
                            )
                        } else {
                            detailView
                        }
                    } settingsContent: {
                        SettingsDetailView(
                            selection: $mainWindowNavigation.settingsCategory,
                            captionViewModel: viewModel,
                            sidebarViewModel: sidebarViewModel,
                            appDatabase: appDatabase,
                            workspaceManagementModel: workspaceManagementModel,
                            onShowUnprocessedRecordings: openUnprocessedRecordingsFromSettings
                        )
                    }
                    .mainDetailPane()
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if viewModel.currentMeetingId == nil {
                            RecordingStartFailureBanner(message: viewModel.recordingStartFailures[nil]) {
                                viewModel.dismissRecordingStartFailure(meetingId: nil)
                            }
                        }
                    }
                    .overlay(alignment: .top) {
                        if !isShowingSettings, !isShowingFullScreenChat {
                            mainDetailHeader
                        }
                    }
                }
            }
            // Hover help beside the right side panel stays clear of it instead of being cut off at its edge.
            .coordinateSpace(name: DahliaWindowHeaderHelpLayout.windowCoordinateSpaceName)
            .layoutPriority(1)
            .overlay(alignment: .top) {
                MainWorkspaceHeader(
                    isVisible: !isShowingSettings,
                    isSidebarVisible: isSidebarVisible,
                    canGoBack: canGoBack,
                    canGoForward: canGoForward,
                    allowsWindowDragging: !isShowingFullScreenChat,
                    onToggleSidebar: toggleSidebar,
                    onSearch: showSearch,
                    onGoBack: goBack,
                    onGoForward: goForward
                )
            }
            .meetingSidebarHoverOverlay(
                sidebarViewModel: sidebarViewModel,
                isVisible: !isShowingSettings,
                onOpenProject: openProjectDetail,
                onEditProject: { handleMeetingSidebarProjectAction($0, .edit) },
                onToggleProjectPin: {
                    mainWindowNavigation.toggleProjectPin($0, workspaceId: sidebarViewModel.currentWorkspace?.id)
                }
            )
            .mainSidebarHelpOverlay(isVisible: !isShowingSettings)
            // Anchored to the main area so it never covers the right side panel's composer.
            .overlay(alignment: .bottomTrailing) {
                if !viewModel.summaryGenerationJobs.isEmpty {
                    SummaryProgressToastView(
                        jobs: viewModel.summaryGenerationJobs,
                        onDismiss: viewModel.dismissSummaryGenerationJob
                    )
                    .padding(16)
                    .opacity(isShowingSettings ? 0 : 1)
                    .allowsHitTesting(!isShowingSettings)
                    .disabled(isShowingSettings)
                    .accessibilityHidden(isShowingSettings)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .animation(.easeInOut(duration: 0.3), value: viewModel.summaryGenerationJobs.map(\.id))
                }
            }
        } sidebar: {
            if shownAgent != nil {
                DahliaBotPanelView(model: botPanel, agents: agents)
            } else {
                ChatSidebarView(
                    coordinator: chatCoordinator,
                    sidebarViewModel: sidebarViewModel,
                    showsHistory: $chatCoordinator.showsHistory,
                    showsConfiguration: $isShowingChatConfiguration,
                    isFullScreen: false,
                    onShowFullScreen: showFullScreenChat,
                    onOpenDetachedSession: openDetachedChat
                )
            }
        }
        .allowsHitTesting(!searchModel.isPresented || isShowingSettings)
        .disabled(searchModel.isPresented && !isShowingSettings)
        .overlay(alignment: .topTrailing) {
            // One fixed place for the side panel toggle: the docked chat, or the shown agent's panel.
            if !isShowingSettings, shownAgent != nil || !isShowingFullScreenChat {
                let isShowingAgent = shownAgent != nil
                let isShown = isShowingAgent ? isBotPanelVisible : chatCoordinator.isDockedVisible
                DahliaWindowHeader(allowsWindowDragging: false, backgroundColor: .clear) {
                    DahliaWindowHeaderIconButton(
                        label: isShowingAgent
                            ? (isShown ? L10n.agentBotHidePanel : L10n.agentBotShowPanel)
                            : (isShown ? L10n.hideChat : L10n.showChat),
                        systemImage: "sidebar.right",
                        action: isShowingAgent ? { isBotPanelVisible.toggle() } : toggleChat
                    )
                    .accessibilityValue(isShown ? L10n.shown : L10n.hidden)
                }
                .frame(width: DahliaDesign.windowHeaderControlSize + 2 * DahliaDesign.windowHeaderHorizontalPadding)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            // The side panel's composer sits at the window's bottom-trailing corner; the full-screen chat anchors its own panel.
            if chatCoordinator.isDockedVisible, !isShowingFullScreenChat {
                ChatConfigurationOverlay(
                    session: chatCoordinator.dockedSession,
                    isPresented: $isShowingChatConfiguration
                )
                .opacity(isShowingSettings ? 0 : 1)
                .allowsHitTesting(!isShowingSettings)
                .disabled(isShowingSettings)
                .accessibilityHidden(isShowingSettings)
            }
        }
    }

    private var presentedContent: some View {
        let isShowingSettings = mainWindowNavigation.isShowingSettings
        return mainContent
            .overlay {
                if searchModel.isPresented {
                    MainSearchOverlay(
                        model: searchModel,
                        sidebarViewModel: sidebarViewModel,
                        appearanceForProject: projectAppearance,
                        onOpenMeeting: openSearchMeeting,
                        onOpenScreenshot: openSearchScreenshot,
                        onOpenProject: openSearchProject,
                        onOpenChat: openFullScreenChatThread
                    )
                    .opacity(isShowingSettings ? 0 : 1)
                    .allowsHitTesting(!isShowingSettings)
                    .disabled(isShowingSettings)
                    .accessibilityHidden(isShowingSettings)
                }
            }
            .overlay {
                if botPanel.draft != nil { DahliaBotSourceEditor(model: botPanel) }
                if agents.draft != nil { AgentEditorView(model: agents, onCreated: { openBotThread($0) }) }
            }
            .confirmationDialog(
                L10n.agentDeleteConfirmation(agents.pendingDeletion?.name ?? ""),
                isPresented: Binding(get: { agents.pendingDeletion != nil }, set: { if !$0 { agents.pendingDeletion = nil } }),
                // The dialog clears `pendingDeletion` as it closes, before the button's task runs; the agent comes from here.
                presenting: agents.pendingDeletion
            ) { agent in
                Button(L10n.delete, role: .destructive) { Task { await agents.delete(agent) } }
            } message: { _ in
                Text(L10n.agentDeleteMessage)
            }
            .screenshotOverlayPresentation(
                presentation: $expandedScreenshot,
                screenshots: { viewModel.screenshotStore.records },
                summaryScreenshotIDs: { viewModel.currentSummaryDocument?.orderedScreenshotIds ?? [] },
                onDownload: viewModel.downloadScreenshot,
                ocrStateProvider: { id, _ in await viewModel.screenshotOCRState(id: id) }
            )
            .projectModalPresentation(
                editorRequest: $projectEditorRequest,
                deletionProject: $projectPendingDeletion,
                projects: sidebarViewModel.allProjectItems,
                appearanceForProject: projectAppearance,
                onCancelEditor: dismissProjectEditor,
                onDeleteFromEditor: requestProjectDeletionFromEditor,
                onSave: saveProjectEditor,
                onCancelDeletion: dismissProjectDeletion,
                onConfirmDeletion: deleteProject
            )
            .summaryGenerationConfirmationPresentation(
                isPresented: $isSummaryGenerationConfirmationPresented,
                viewModel: viewModel,
                sidebarViewModel: sidebarViewModel
            )
    }

    var body: some View {
        presentedContent
            .background { chatNavigationObservation }
            .onReceive(NotificationCenter.default.publisher(for: AgentLearningSettings.openAgent)) { notification in
                guard let agent = notification.object as? AgentRecord else { return }
                mainWindowNavigation.dismissSettingsModal()
                mainWindowNavigation.dismissSettings()
                isBotPanelVisible = true
                MainWindowOpener.shared.openMainWindow()
                openBotThread(agent, tab: notification.userInfo?["settings"] as? Bool == true ? .settings : nil)
            }
            .onReceive(NotificationCenter.default.publisher(for: AgentLearningSettings.openThread)) { notification in
                guard let id = notification.object as? String else { return }
                Task {
                    guard let thread = try? await PiChatService.shared.loadThread(id: id) else { return }
                    mainWindowNavigation.dismissSettingsModal()
                    mainWindowNavigation.dismissSettings()
                    openFullScreenChatThread(ChatThreadSummary(id: thread.id, title: thread.title, updatedAt: .now))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: AgentLearningSettings.sendChat)) { notification in
                guard let prompt = notification.object as? String else { return }
                mainWindowNavigation.dismissSettingsModal()
                mainWindowNavigation.dismissSettings()
                mainWindowNavigation.recordNavigation(to: .chat)
                restoreFullScreenChatPresentation()
                if let previousID = chatCoordinator.sendInNewDockedChat(prompt, showDockedSidebar: false) {
                    MainWindowOpener.shared.openChatWindow(sessionID: previousID)
                }
            }
            .onChange(of: mainWindowNavigation.isShowingSettings ? nil : shownAgent?.id, initial: true) { _, agentID in
                botPanel.agentID = agentID
            }
            .task(id: appDatabase.map(ObjectIdentifier.init)) {
                if let dbQueue = appDatabase?.dbQueue { await chatCoordinator.observeSettledThreads(in: dbQueue) }
            }
            .task(id: botPanel.inboxObservationID) {
                if let dbQueue = appDatabase?.dbQueue { await botPanel.observeInbox(in: dbQueue) }
            }
            .task(id: botPanel.agentID) {
                if let dbQueue = appDatabase?.dbQueue { await botPanel.observeTasks(in: dbQueue) }
            }
            .task {
                if let dbQueue = appDatabase?.dbQueue { await agents.observeOpenItems(in: dbQueue) }
            }
            .task(id: sidebarViewModel.currentWorkspace?.id) {
                await sidebarViewModel.refreshUnprocessedRecordings()
            }
            .onChange(of: sidebarViewModel.currentWorkspace?.id) {
                chatCoordinator.showsHistory = false
                dismissChatConfiguration()
                searchModel.resetForWorkspaceChange(using: sidebarViewModel)
                syncChatContext()
            }
            .onChange(of: viewModel.batchTranscriptionState) { _, state in
                guard state?.changesUnprocessedRecordingsProjection != false else { return }
                Task { await sidebarViewModel.refreshUnprocessedRecordings() }
            }
            .onChange(of: viewModel.offscreenBatchTranscriptionChangeToken) { _, _ in
                Task { await sidebarViewModel.refreshUnprocessedRecordings() }
            }
            .alert(item: $viewModel.batchTranscriptionRecoveryAlert) { alert in
                Alert(
                    title: Text(L10n.batchTranscriptionRecoveryFailedTitle),
                    message: Text(alert.message),
                    primaryButton: .default(Text(L10n.retry), action: viewModel.retryBatchTranscriptionRecovery),
                    secondaryButton: .cancel()
                )
            }
            .onChange(of: sidebarViewModel.selectedMeetingIds) { oldValue, newValue in
                guard oldValue != newValue else { return }
                if !newValue.isEmpty {
                    mainWindowNavigation.showMeetings()
                    isShowingUnprocessedRecordings = false
                }
                if newValue.count == 1,
                   let meetingID = newValue.first,
                   Self.shouldRecordMeetingNavigation(
                       isRecordingStartPending: viewModel.isRecordingStartPending,
                       hasDraftMeeting: viewModel.hasDraftMeeting
                   ) {
                    mainWindowNavigation.recordNavigation(to: .meeting(meetingID))
                }
                if newValue.count != 1 {
                    if !newValue.isEmpty || !viewModel.hasDraftMeeting {
                        viewModel.clearCurrentMeeting()
                    }
                }
                if newValue.isEmpty {
                    mainWindowNavigation.recordUpcomingScheduleIfVisible(isShowingUpcomingSchedule)
                }
                syncChatContext()
            }
            .onChange(of: sidebarViewModel.selectedMeetingDetail) { _, _ in
                loadSelectedMeetingIfPossible()
            }
            .onChange(of: canLoadSelectedMeeting) { _, canLoad in
                guard canLoad else { return }
                loadSelectedMeetingIfPossible()
            }
            .onChange(of: viewModel.currentMeetingId) { oldId, newId in
                guard oldId != newId else { return }
                if let newId,
                   sidebarViewModel.selectedMeetingId != newId,
                   Self.shouldSelectCurrentMeeting(newId, at: mainWindowNavigation.currentLocation) {
                    sidebarViewModel.selectMeeting(newId)
                }
                syncChatContext()
            }
            .onChange(of: viewModel.draftMeeting) { _, newDraft in
                if newDraft != nil {
                    syncDraftNavigation()
                }
                syncChatContext()
            }
            .onChange(of: viewModel.pendingDraftMaterializations, initial: true) { _, _ in
                for materialization in viewModel.consumeDraftMaterializations() {
                    mainWindowNavigation.replaceDraftNavigation(
                        draftID: materialization.draftID,
                        with: materialization.meetingID
                    )
                }
            }
            .onChange(of: viewModel.noteText) { _, _ in
                syncDraftNavigation()
            }
            .onChange(of: mainWindowNavigation.section) { _, section in
                switch section {
                case .projects:
                    prepareSectionWithoutMeeting()
                case .meetings:
                    recordShownMeetingsLocation()
                    syncChatContext()
                case .chat:
                    break
                }
            }
            .onChange(of: sidebarViewModel.workspaceChangeToken) { _, _ in
                // MCP ヘルパーなど別プロセスが要約を書き換えた場合に Summary タブを追従させる。
                viewModel.reloadSummaryDocument()
            }
            .onAppear {
                prepareInitialPresentation()
            }
            .task { syncChatContext() }
    }

    private var chatNavigationObservation: some View {
        Color.clear
            .onChange(of: chatCoordinator.dockedSessionID) { recordVisibleChatSession() }
            .onChange(of: chatCoordinator.dockedSession.backendThreadID) { bindVisibleChatThread() }
    }

}

private extension ContentView {
    private var isShowingFullScreenChat: Bool {
        mainWindowNavigation.section == .chat
    }

    /// The chat section shows Dahlia's own chat, not an Omnigent session; only then does the docked chat follow it.
    private var isShowingDahliaChat: Bool {
        isShowingFullScreenChat && omnigentSessionID == nil
    }

    /// The agent whose current thread the main area shows, so its panel takes the side frame.
    private var shownAgent: AgentRecord? {
        isShowingDahliaChat ? agents.agent(currentThread: chatCoordinator.dockedSession.backendThreadID) : nil
    }

    private func openBotThread(_ agent: AgentRecord, tab: DahliaBotPanelModel.Tab? = nil) {
        let request = UUID()
        agentNavigationID = request
        let origin = mainWindowNavigation.currentLocation
        Task {
            guard let id = try? await PiChatService.shared.botThread(agent.id) else { return }
            // Its thread may be new, and the panel follows the thread the main area shows.
            await agents.refresh()
            guard !Task.isCancelled, agentNavigationID == request, mainWindowNavigation.currentLocation == origin else { return }
            if tab == nil, chatCoordinator.detachedSessionID(showingThread: id) != nil {
                openFullScreenChatThread(ChatThreadSummary(id: id, title: agent.name, updatedAt: .now))
                return
            }
            let destination = MainWindowLocation.chatThread(accountID: chatCoordinator.dockedSession.accountID, threadID: id)
            mainWindowNavigation.recordNavigation(to: destination)
            restoreFullScreenChatPresentation()
            chatCoordinator.showsHistory = false
            if await botPanel.open(
                agentID: agent.id, thread: ChatThreadSummary(id: id, title: agent.name, updatedAt: .now),
                tab: tab, using: chatCoordinator, onDisplacedSession: openDetachedChat,
                isCurrent: { agentNavigationID == request && mainWindowNavigation.currentLocation == destination }
            ) {
                MainWindowOpener.shared.openMainWindow()
            }
        }
    }

    private var omnigentSessionID: String? {
        mainWindowNavigation.shownOmnigentSessionID(for: WorkspaceAISettingsModel.shared.omnigentConnectionID)
    }

    private func openOmnigentSession(_ id: String) {
        guard let connectionID = WorkspaceAISettingsModel.shared.omnigentConnectionID else { return }
        mainWindowNavigation.recordNavigation(to: .omnigentSession(connectionID: connectionID, sessionID: id))
        restoreOmnigentPresentation()
    }

    /// Like the full-screen chat, without moving the docked chat into the main area.
    private func restoreOmnigentPresentation() {
        dismissChatConfiguration()
        isSidebarVisible = true
        sidebarViewModel.clearMeetingSelection()
    }

    /// Recording and calendar entry points switch to the meetings section without naming a location; the history records
    /// what the section shows, so going back returns to the screen that was shown before.
    private func recordShownMeetingsLocation() {
        guard mainWindowNavigation.currentLocation.section != .meetings else { return }
        let location: MainWindowLocation = if let draftMeeting = viewModel.draftMeeting {
            .meetingDraft(draftMeeting, noteText: viewModel.noteText)
        } else if isShowingUnprocessedRecordings {
            .unprocessedRecordings
        } else if let meetingID = sidebarViewModel.selectedMeetingId ?? viewModel.currentMeetingId {
            .meeting(meetingID)
        } else {
            .upcomingSchedule
        }
        mainWindowNavigation.recordNavigation(to: location)
    }

    private func syncDraftNavigation() {
        guard let draftMeeting = viewModel.draftMeeting else { return }
        mainWindowNavigation.updateDraftNavigation(draftMeeting, noteText: viewModel.noteText)
    }

    private func toggleSidebar() {
        isSidebarVisible.toggle()
    }

    private func toggleChat() {
        if chatCoordinator.isDockedVisible {
            chatCoordinator.showsHistory = false
            dismissChatConfiguration()
            chatCoordinator.hideDocked()
        } else {
            chatCoordinator.showDocked()
        }
    }

    /// An Omnigent session in the main area stays there while the hidden docked chat changes.
    private func recordVisibleChatSession() {
        guard isShowingDahliaChat else { return }
        mainWindowNavigation.recordNavigation(to: currentChatLocation)
    }

    private func bindVisibleChatThread() {
        guard isShowingDahliaChat, let threadID = chatCoordinator.dockedSession.backendThreadID else { return }
        mainWindowNavigation.bindCurrentChatThread(accountID: chatCoordinator.dockedSession.accountID, threadID: threadID)
    }

    private var currentChatLocation: MainWindowLocation {
        chatCoordinator.dockedLocation
    }

    private func showFullScreenChat() {
        mainWindowNavigation.recordNavigation(to: currentChatLocation)
        restoreFullScreenChatPresentation()
    }

    private func restoreFullScreenChatPresentation() {
        // The side panel's picker overlay is hidden in full screen, which anchors its own.
        dismissChatConfiguration()
        isSidebarVisible = true
        chatCoordinator.enterFullScreen(workspaceID: sidebarViewModel.currentWorkspace?.id)
        sidebarViewModel.clearMeetingSelection()
    }

    private func startNewFullScreenChat() {
        mainWindowNavigation.recordNavigation(to: .chat)
        restoreFullScreenChatPresentation()
        chatCoordinator.showsHistory = false
        dismissChatConfiguration()
        chatCoordinator.newDockedChat(showDockedSidebar: false)
    }

    private func openFullScreenChatThread(_ thread: ChatThreadSummary) {
        // A thread already open in its own window comes forward there; the main area stays as it is.
        if let detachedID = chatCoordinator.detachedSessionID(showingThread: thread.id) {
            openDetachedChat(detachedID)
        } else {
            mainWindowNavigation.recordNavigation(to: .chatThread(accountID: chatCoordinator.dockedSession.accountID, threadID: thread.id))
            restoreFullScreenChatPresentation()
            chatCoordinator.showsHistory = false
        }
        Task {
            _ = await chatCoordinator.openHistoryThread(thread, showDockedSidebar: false)
        }
    }

    private func dismissChatConfiguration() {
        isShowingChatConfiguration = false
    }

    private func showSearch() {
        searchModel.present(using: sidebarViewModel)
    }

    private func openSearchMeeting(_ id: UUID) {
        guard viewModel.canChangeDisplayedMeeting else { return }
        let wasShowingFullScreenChat = isShowingFullScreenChat
        mainWindowNavigation.showMeetings()
        isShowingUnprocessedRecordings = false
        sidebarViewModel.selectMeeting(id)
        mainWindowNavigation.recordMeetingActivationFromChat(id, isShowingChat: wasShowingFullScreenChat)
    }

    private func openSearchScreenshot(_ result: ScreenshotSearchResult) {
        guard viewModel.canChangeDisplayedMeeting else { return }
        viewModel.requestOpenScreenshotID = result.id
        openSearchMeeting(result.meetingID)
    }

    private func openSearchProject(_ id: UUID) {
        openProjectDetail(id)
    }

    private func handleMeetingSidebarProjectAction(_ id: UUID, _ intent: ProjectNavigationIntent) {
        guard let project = sidebarViewModel.allProjectItems.first(where: { $0.projectId == id }) else { return }
        switch intent {
        case .edit:
            presentProjectEditor(project)
        case .delete:
            projectPendingDeletion = project
        }
    }

    private func openDetachedChat(_ sessionID: ChatSessionID) {
        openWindow(id: WindowID.chat, value: sessionID)
    }

    private func syncChatContext() {
        if isShowingFullScreenChat {
            // An Omnigent session leaves the docked chat and its context as they were.
            if isShowingDahliaChat { chatCoordinator.enterFullScreen(workspaceID: sidebarViewModel.currentWorkspace?.id) }
            return
        }
        if mainWindowNavigation.section == .projects {
            let projectID: UUID? = if case let .project(id) = mainWindowNavigation.currentLocation { id } else { nil }
            chatCoordinator.updateCurrentContext(
                workspaceID: sidebarViewModel.currentWorkspace?.id,
                meetingID: nil,
                projectID: projectID,
                draftMeeting: nil,
                dbQueue: sidebarViewModel.dbQueue
            )
            return
        }
        guard sidebarViewModel.selectedMeetingIds.count <= 1 else {
            chatCoordinator.updateCurrentContext(
                workspaceID: sidebarViewModel.currentWorkspace?.id,
                meetingID: nil,
                draftMeeting: nil,
                dbQueue: sidebarViewModel.dbQueue
            )
            return
        }

        let draftMeeting = viewModel.draftMeeting
        chatCoordinator.updateCurrentContext(
            workspaceID: sidebarViewModel.currentWorkspace?.id,
            meetingID: draftMeeting == nil
                ? sidebarViewModel.selectedMeetingId ?? viewModel.currentMeetingId
                : nil,
            draftMeeting: draftMeeting,
            dbQueue: sidebarViewModel.dbQueue
        )
    }

    private var isShowingUpcomingSchedule: Bool {
        mainWindowNavigation.section == .meetings
            && sidebarViewModel.selectedMeetingIds.isEmpty
            && !viewModel.hasDraftMeeting
            && viewModel.currentMeetingId == nil
            && !isShowingUnprocessedRecordings
    }

    private var canGoBack: Bool {
        mainWindowNavigation.canGoBack && canNavigateHistory
    }

    private var canGoForward: Bool { mainWindowNavigation.canGoForward && canNavigateHistory }

    private var hasMeetingDetail: Bool { viewModel.hasDraftMeeting || viewModel.currentMeetingId != nil }

    private var canLoadSelectedMeeting: Bool {
        Self.canLoadMeetingSelection(
            isRecordingStartPending: viewModel.isRecordingStartPending,
            isFinalizingRecording: viewModel.isFinalizingRecording
        )
    }

    private var canNavigateHistory: Bool {
        viewModel.canChangeDisplayedMeeting
    }

    @ViewBuilder
    private var mainDetailHeader: some View {
        if let workspace = sidebarViewModel.currentWorkspace {
            MainDetailHeader(
                reservesChatControl: !chatCoordinator.isDockedVisible,
                leadingInset: isSidebarVisible ? 0 : MainWorkspaceHeader.controlsWidth
            ) {
                MainNavigationBreadcrumbs(
                    workspace: workspace,
                    workspaces: workspaceManagementModel.workspaces,
                    projects: sidebarViewModel.projectItemsByID,
                    projectID: headerProjectID,
                    meetingTitle: headerMeetingTitle,
                    dbQueue: sidebarViewModel.dbQueue,
                    onOpenMeeting: openProjectMeeting,
                    appearanceForProject: projectAppearance,
                    onSelectWorkspace: onSelectWorkspace,
                    onShowProjects: { showWorkspacePage(.workspaceHome) },
                    onOpenProject: openProjectDetail
                )
            }
            .id(sidebarViewModel.currentWorkspace?.id)
        }
    }

    private var headerMeetingTitle: String? {
        guard mainWindowNavigation.section == .meetings,
              !isShowingFullScreenChat,
              !isShowingUnprocessedRecordings,
              sidebarViewModel.selectedMeetingIds.count <= 1,
              !Self.isMeetingSelectionPending(
                  selectedMeetingID: sidebarViewModel.selectedMeetingId,
                  currentMeetingID: viewModel.currentMeetingId
              ) else { return nil }
        if let id = viewModel.currentMeetingId {
            guard let meeting = sidebarViewModel.selectedMeetingDetail, meeting.meetingId == id else { return "" }
            return meeting.meetingName
        }
        return viewModel.hasDraftMeeting ? viewModel.draftMeetingTitle : nil
    }

    private var headerProjectID: UUID? {
        if case let .project(id) = mainWindowNavigation.currentLocation { return id }
        return headerMeetingTitle != nil ? viewModel.currentProjectId : nil
    }

    @ViewBuilder
    private var detailView: some View {
        if isShowingUnprocessedRecordings {
            UnprocessedRecordingsView(
                items: sidebarViewModel.unprocessedRecordingItems,
                captionViewModel: viewModel,
                sidebarViewModel: sidebarViewModel
            )
        } else if sidebarViewModel.selectedMeetingIds.count > 1 {
            MultipleMeetingSelectionView(
                viewModel: viewModel,
                sidebarViewModel: sidebarViewModel,
                onPresentSummaryGeneration: presentSummaryGeneration
            )
        } else if Self.isMeetingSelectionPending(
            selectedMeetingID: sidebarViewModel.selectedMeetingId,
            currentMeetingID: viewModel.currentMeetingId
        ) {
            meetingLoadingPlaceholder
        } else if hasMeetingDetail {
            ControlPanelView(
                viewModel: viewModel,
                sidebarViewModel: sidebarViewModel,
                recordingCoordinator: recordingCoordinator,
                onPresentSummaryGeneration: presentSummaryGeneration,
                selectedTab: $selectedDetailTab,
                expandedScreenshot: $expandedScreenshot
            )
        } else {
            CalendarScheduleView(
                onSelectEvent: recordingCoordinator.openCalendarEvent,
                onJoinEvent: recordingCoordinator.joinCalendarEventAndStartRecording,
                canStartRecording: recordingCoordinator.canStartNewMeeting
            )
        }
    }

    private func presentSummaryGeneration() {
        isSummaryGenerationConfirmationPresented = true
    }

    @ViewBuilder
    private var meetingLoadingPlaceholder: some View {
        if let error = sidebarViewModel.selectedMeetingDetailLoadError {
            ContentUnavailableView {
                Label(L10n.meetingListLoadFailed, systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button(L10n.retry, action: sidebarViewModel.startSelectedMeetingObservationIfNeeded)
            }
        } else {
            ProgressView(L10n.loadingMeetings)
        }
    }

    private func returnToCalendarSchedule() {
        guard Self.returnToCalendarSchedule(
            viewModel: viewModel, sidebarViewModel: sidebarViewModel, navigation: mainWindowNavigation
        ) else { return }
        isShowingUnprocessedRecordings = false
    }

    private func showUnprocessedRecordings() {
        guard Self.showUnprocessedRecordings(
            viewModel: viewModel, sidebarViewModel: sidebarViewModel, navigation: mainWindowNavigation
        ) else { return }
        isShowingUnprocessedRecordings = true
        Task { await sidebarViewModel.refreshUnprocessedRecordings() }
    }

    private func openUnprocessedRecordingsFromSettings(workspaceID: UUID) {
        guard viewModel.canChangeDisplayedMeeting else { return }
        if sidebarViewModel.currentWorkspace?.id != workspaceID {
            guard let workspace = workspaceManagementModel.workspaces.first(where: { $0.id == workspaceID }) else { return }
            onSelectWorkspace(workspace)
            guard sidebarViewModel.currentWorkspace?.id == workspaceID else { return }
        }
        showUnprocessedRecordings()
    }

    private func displayUpcomingSchedule() {
        mainWindowNavigation.showMeetings()
        isShowingUnprocessedRecordings = false
        if viewModel.hasDraftMeeting || sidebarViewModel.selectedMeetingIds.isEmpty {
            viewModel.clearCurrentMeeting()
        }
        sidebarViewModel.clearMeetingSelection()
    }

    private func displayUnprocessedRecordings() {
        mainWindowNavigation.showMeetings()
        viewModel.clearCurrentMeeting()
        sidebarViewModel.clearMeetingSelection()
        isShowingUnprocessedRecordings = true
        Task { await sidebarViewModel.refreshUnprocessedRecordings() }
    }

    private func showProjectCatalog() {
        showWorkspacePage(.projects)
    }

    private func showWorkspacePage(_ location: MainWindowLocation) {
        mainWindowNavigation.recordNavigation(to: location)
        syncChatContext()
    }

    private func openProjectDetail(_ id: UUID) {
        mainWindowNavigation.recordNavigation(to: .project(id))
        syncChatContext()
    }

    private func openProjectMeeting(_ id: UUID) {
        guard viewModel.canChangeDisplayedMeeting else { return }
        mainWindowNavigation.showMeetings()
        sidebarViewModel.selectMeeting(id)
    }

    private func presentProjectCreation() {
        guard sidebarViewModel.canEditCurrentWorkspace else { return }
        projectEditorRequest = .create
    }

    private func presentProjectEditor(_ project: ProjectOverviewItem) {
        projectEditorRequest = .edit(project)
    }

    private func dismissProjectEditor() {
        projectEditorRequest = nil
    }

    private func requestProjectDeletionFromEditor(_ project: ProjectOverviewItem) {
        projectPendingDeletion = project
    }

    private func dismissProjectDeletion() {
        projectPendingDeletion = nil
    }

    private func saveProjectEditor(
        request: ProjectEditorRequest,
        name: String,
        description: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        appearance: ProjectAppearance
    ) async -> String? {
        switch request {
        case .create:
            createProject(
                name: name,
                description: description,
                parentProjectId: parentProjectId,
                projectType: projectType,
                appearance: appearance
            )
        case let .edit(project):
            await updateProject(
                project,
                name: name,
                description: description,
                parentProjectId: parentProjectId,
                projectType: projectType,
                appearance: appearance,
                expectedRevision: project.revision
            )
        }
    }

    private func createProject(
        name: String,
        description: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        appearance: ProjectAppearance
    ) -> String? {
        guard sidebarViewModel.createProject(
            name: name,
            parentProjectId: parentProjectId,
            projectType: parentProjectId == nil ? projectType : nil,
            description: description,
            appearance: parentProjectId == nil ? appearance : nil
        ) != nil else {
            return sidebarViewModel.lastError ?? L10n.projectCreationFailedDescription
        }

        dismissProjectEditor()
        showProjectCatalog()
        return nil
    }

    private func updateProject(
        _ project: ProjectOverviewItem,
        name: String,
        description: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        appearance: ProjectAppearance,
        expectedRevision: Int
    ) async -> String? {
        let projectDataChanged = name != projectDisplayName(project)
            || (parentProjectId == nil && appearance != projectAppearance(project))
            || description != project.projectDescription
            || parentProjectId != project.parentProjectId
            || (parentProjectId == nil && projectType != project.effectiveProjectType)
        if projectDataChanged {
            guard await sidebarViewModel.updateProject(
                id: project.projectId,
                name: name,
                parentProjectId: parentProjectId,
                projectType: projectType,
                description: description,
                expectedRevision: expectedRevision,
                appearance: parentProjectId == nil ? appearance : nil
            ) != nil else {
                return sidebarViewModel.lastError ?? L10n.projectOperationFailedDescription
            }
        }

        dismissProjectEditor()
        return nil
    }

    private func projectAppearance(_ project: ProjectOverviewItem) -> ProjectAppearance {
        mainWindowNavigation.projectAppearance(
            for: project.projectId,
            in: sidebarViewModel.projectItemsByID,
            workspaceId: sidebarViewModel.currentWorkspace?.id
        )
    }

    private func projectAppearance(_ projectId: UUID) -> ProjectAppearance {
        mainWindowNavigation.projectAppearance(
            for: projectId,
            in: sidebarViewModel.projectItemsByID,
            workspaceId: sidebarViewModel.currentWorkspace?.id
        )
    }

    private func projectDisplayName(_ project: ProjectOverviewItem) -> String {
        project.projectDisplayName.nilIfBlank
            ?? project.projectName.split(separator: "/").last.map(String.init)
            ?? project.projectName
    }

    private func prepareSectionWithoutMeeting() {
        isShowingUnprocessedRecordings = false
        viewModel.clearCurrentMeetingForProjectNavigation()
        sidebarViewModel.clearMeetingSelection()
        syncChatContext()
    }

    private func prepareInitialPresentation() {
        if mainWindowNavigation.hasInitializedNavigationHistory {
            restoreCurrentPresentation()
            return
        }
        if isShowingFullScreenChat {
            mainWindowNavigation.initializeNavigationHistoryIfNeeded(to: .chat)
            restoreFullScreenChatPresentation()
            return
        }
        if mainWindowNavigation.section == .projects {
            prepareSectionWithoutMeeting()
            mainWindowNavigation.initializeNavigationHistoryIfNeeded(
                to: .projects
            )
            return
        }
        if sidebarViewModel.selectedMeetingIds.count == 1,
           let detail = sidebarViewModel.selectedMeetingDetail,
           viewModel.currentMeetingId != detail.meetingId {
            handleMeetingSelection(detail)
        }
        let initialLocation = sidebarViewModel.selectedMeetingId.map(MainWindowLocation.meeting)
            ?? .upcomingSchedule
        mainWindowNavigation.initializeNavigationHistoryIfNeeded(to: initialLocation)
        syncChatContext()
    }

    private func restoreCurrentPresentation() {
        if sidebarViewModel.selectedMeetingIds.count > 1 {
            mainWindowNavigation.showMeetings()
            isShowingUnprocessedRecordings = false
            syncChatContext()
            return
        }

        restoreNavigation(mainWindowNavigation.currentLocation)
        syncChatContext()
    }

    private func goBack() {
        guard canNavigateHistory else { return }
        Task {
            await mainWindowNavigation.goBack(
                validatingWith: validateNavigation,
                restoringWith: restoreNavigation
            )
        }
    }

    private func goForward() {
        guard canNavigateHistory else { return }
        Task {
            await mainWindowNavigation.goForward(
                validatingWith: validateNavigation,
                restoringWith: restoreNavigation
            )
        }
    }

    private func validateNavigation(_ location: MainWindowLocation) async -> Bool {
        switch location {
        case .upcomingSchedule, .unprocessedRecordings, .chat:
            return true
        case .omnigentSession:
            // A session of another account's workspace cannot be shown after the account changed.
            return location.omnigentSessionID(for: WorkspaceAISettingsModel.shared.omnigentConnectionID) != nil
        case let .chatThread(accountID, threadID):
            return await chatCoordinator.canRestoreThread(id: threadID, accountID: accountID)
        case let .meeting(meetingID):
            let selectedMeetingIds = sidebarViewModel.selectedMeetingIds
            let draftMeeting = viewModel.draftMeeting
            let currentMeetingID = viewModel.currentMeetingId
            let isRecordingStartPending = viewModel.isRecordingStartPending
            let isFinalizingRecording = viewModel.isFinalizingRecording
            let exists = await sidebarViewModel.containsMeeting(id: meetingID)
            guard canNavigateHistory,
                  sidebarViewModel.selectedMeetingIds == selectedMeetingIds,
                  viewModel.draftMeeting == draftMeeting,
                  viewModel.currentMeetingId == currentMeetingID,
                  viewModel.isRecordingStartPending == isRecordingStartPending,
                  viewModel.isFinalizingRecording == isFinalizingRecording else {
                mainWindowNavigation.cancelHistoryNavigation()
                return false
            }
            return exists
        case .meetingDraft:
            return sidebarViewModel.dbQueue != nil && sidebarViewModel.currentWorkspace != nil
        case .projects, .workspaceHome, .artifacts:
            return true
        case let .project(projectID):
            return sidebarViewModel.allProjectItems.contains(where: { $0.projectId == projectID })
        }
    }

    private func restoreNavigation(_ location: MainWindowLocation) {
        switch location {
        case .upcomingSchedule:
            displayUpcomingSchedule()
        case .unprocessedRecordings:
            displayUnprocessedRecordings()
        case let .meeting(meetingID):
            mainWindowNavigation.showMeetings()
            isShowingUnprocessedRecordings = false
            sidebarViewModel.selectMeeting(meetingID)
        case let .meetingDraft(draftMeeting, noteText):
            guard let dbQueue = sidebarViewModel.dbQueue,
                  let workspace = sidebarViewModel.currentWorkspace else { return }
            mainWindowNavigation.showMeetings()
            isShowingUnprocessedRecordings = false
            guard viewModel.draftMeeting?.id != draftMeeting.id else { return }
            sidebarViewModel.clearMeetingSelection()
            viewModel.restoreDraftMeeting(
                draftMeeting,
                noteText: noteText,
                dbQueue: dbQueue,
                workspaceURL: workspace.url
            )
        case .projects, .project, .workspaceHome, .artifacts:
            mainWindowNavigation.showProjects()
        case .chat:
            restoreFullScreenChatPresentation()
            if chatCoordinator.dockedSession.backendThreadID != nil {
                chatCoordinator.newDockedChat(showDockedSidebar: false)
            }
        case let .chatThread(accountID, threadID):
            restoreFullScreenChatPresentation()
            Task {
                guard mainWindowNavigation.currentLocation == location,
                      chatCoordinator.dockedSession.accountID == accountID else { return }
                let thread = ChatThreadSummary(id: threadID, title: "", updatedAt: .now)
                _ = await chatCoordinator.openHistoryThread(thread, showDockedSidebar: false, reattachDetachedSession: true)
            }
        case .omnigentSession:
            restoreOmnigentPresentation()
        }
        syncChatContext()
    }

    private func deleteProject(
        _ project: ProjectOverviewItem,
        meetingDisposition: ProjectMeetingDisposition,
        deletesSummaryFiles: Bool
    ) async -> String? {
        guard await sidebarViewModel.deleteProjectHierarchy(
            id: project.projectId,
            meetingDisposition: meetingDisposition,
            deletesSummaryFiles: deletesSummaryFiles
        ) else {
            return sidebarViewModel.lastError ?? L10n.projectOperationFailedDescription
        }
        dismissProjectEditor()
        return nil
    }

    private func handleMeetingSelection(_ detail: MeetingDetailItem) {
        guard let dbQueue = sidebarViewModel.dbQueue,
              let workspace = sidebarViewModel.currentWorkspace,
              sidebarViewModel.selectedMeetingId == detail.meetingId,
              detail.workspaceId == workspace.id else { return }

        viewModel.loadMeeting(
            detail.meetingId,
            dbQueue: dbQueue,
            projectURL: detail.projectName.flatMap { projectName in
                workspace.url?.appending(path: projectName, directoryHint: .isDirectory)
            },
            projectId: detail.projectId,
            projectName: detail.projectName,
            workspaceURL: workspace.url
        )
    }

    private func loadSelectedMeetingIfPossible() {
        guard canLoadSelectedMeeting,
              let detail = sidebarViewModel.selectedMeetingDetail,
              detail.meetingId != viewModel.currentMeetingId else { return }
        handleMeetingSelection(detail)
    }
}

extension ContentView {
    @discardableResult
    static func returnToCalendarSchedule(
        viewModel: CaptionViewModel,
        sidebarViewModel: SidebarViewModel,
        navigation: MainWindowNavigation
    ) -> Bool {
        guard viewModel.canChangeDisplayedMeeting else { return false }
        navigation.recordNavigation(to: .upcomingSchedule)
        navigation.showMeetings()
        viewModel.clearCurrentMeeting()
        sidebarViewModel.clearMeetingSelection()
        return true
    }

    @discardableResult
    static func showUnprocessedRecordings(
        viewModel: CaptionViewModel,
        sidebarViewModel: SidebarViewModel,
        navigation: MainWindowNavigation
    ) -> Bool {
        guard viewModel.canChangeDisplayedMeeting else { return false }
        navigation.openUnprocessedRecordings()
        viewModel.clearCurrentMeeting()
        sidebarViewModel.clearMeetingSelection()
        return true
    }

    static func shouldRecordMeetingNavigation(
        isRecordingStartPending: Bool,
        hasDraftMeeting: Bool
    ) -> Bool {
        !isRecordingStartPending || !hasDraftMeeting
    }

    static func shouldSelectCurrentMeeting(
        _ meetingID: UUID,
        at location: MainWindowLocation
    ) -> Bool {
        switch location {
        case .meetingDraft:
            true
        case .meeting(meetingID):
            true
        default:
            false
        }
    }

    static func canLoadMeetingSelection(
        isRecordingStartPending: Bool,
        isFinalizingRecording: Bool
    ) -> Bool {
        !isRecordingStartPending && !isFinalizingRecording
    }

    static func isMeetingSelectionPending(
        selectedMeetingID: UUID?,
        currentMeetingID: UUID?
    ) -> Bool {
        selectedMeetingID != nil && selectedMeetingID != currentMeetingID
    }
}
