import DahliaDomain
import DahliaFoundation
import SwiftUI

package extension ContentView {
    var mainContent: some View {
        let isShowingSettings = mainWindowNavigation.isShowingSettings

        return MainChatSplitView(
            width: mainWindowNavigation.chatSidebarWidth,
            contentMinimumWidth: isSidebarVisible || isShowingSettings
                ? MainSidebarLayout.minimumSplitWidth
                : MainSidebarLayout.minimumDetailWidth,
            // The same frame holds the docked chat beside other content, and Dahlia Bot's panel beside its thread.
            isVisible: !isShowingSettings
                && mainWindowNavigation.section != .inbox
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
                            isShowingChat: isShowingFullScreenChat,
                            onNewChat: startNewFullScreenChat,
                            onOpenChatThread: openFullScreenChatThread,
                            onOpenChatSession: openFullScreenChatSession,
                            agents: agents,
                            onOpenBot: { openBotThread($0) },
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
                        if mainWindowNavigation.section == .inbox {
                            AgentInboxView(
                                model: inboxModel, inbox: appDatabase?.agentInbox, onOpenAgent: { openBotThread($0) },
                                headerLeadingInset: isSidebarVisible ? 0 : MainWorkspaceHeader.controlsWidth
                            )
                        } else if mainWindowNavigation.section == .projects {
                            ProjectManagementView(
                                sidebarViewModel: sidebarViewModel,
                                captionViewModel: viewModel,
                                recordingCoordinator: recordingCoordinator,
                                mainWindowNavigation: mainWindowNavigation,
                                onCreateProject: presentProjectCreation,
                                onOpenProject: openProjectDetail,
                                onOpenMeeting: openProjectMeeting,
                                onShowProjectCatalog: showProjectCatalog,
                                onEditProject: presentProjectEditor,
                                onRequestProjectDeletion: { projectPendingDeletion = $0 }
                            )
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
                        if viewModel.details.currentMeetingId == nil {
                            RecordingStartFailureBanner(message: viewModel.recordingStartFailures[nil]) {
                                viewModel.dismissRecordingStartFailure(meetingId: nil)
                            }
                        }
                    }
                    .overlay(alignment: .top) {
                        if !isShowingSettings, !isShowingFullScreenChat, mainWindowNavigation.section != .inbox {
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
                if !viewModel.summaries.summaryGenerationJobs.isEmpty {
                    SummaryProgressToastView(
                        jobs: viewModel.summaries.summaryGenerationJobs,
                        onDismiss: viewModel.summaries.dismissSummaryGenerationJob
                    )
                    .padding(16)
                    .opacity(isShowingSettings ? 0 : 1)
                    .allowsHitTesting(!isShowingSettings)
                    .disabled(isShowingSettings)
                    .accessibilityHidden(isShowingSettings)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .animation(.easeInOut(duration: 0.3), value: viewModel.summaries.summaryGenerationJobs.map(\.id))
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
            if !isShowingSettings, mainWindowNavigation.section != .inbox, shownAgent != nil || !isShowingFullScreenChat {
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
            if chatCoordinator.isDockedVisible, !isShowingFullScreenChat, mainWindowNavigation.section != .inbox {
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

    var presentedContent: some View {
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
            }
            .agentEditor(model: agents) { openBotThread($0) }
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
                store: viewModel.screenshotCapture,
                summaryScreenshotIDs: { viewModel.summaries.currentSummaryDocument?.orderedScreenshotIds ?? [] }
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

    func handleChatNavigation(_ destination: ChatNavigationCommand.Destination) {
        let request = UUID()
        agentNavigationID = request
        let generation = mainWindowNavigation.navigationGeneration
        switch destination {
        case let .agent(agent, showsSettings):
            mainWindowNavigation.agentChatRevision += 1
            mainWindowNavigation.dismissSettingsModal()
            mainWindowNavigation.dismissSettings()
            isBotPanelVisible = true
            windowOpener.openMainWindow()
            openBotThread(agent, tab: showsSettings ? .settings : nil)
        case let .agentLink(link):
            Task {
                await agents.refresh()
                guard !Task.isCancelled, agentNavigationID == request, mainWindowNavigation.navigationGeneration == generation,
                      let agent = agents.summaries.first(where: { $0.agent.directory == link.directory })?.agent else { return }
                if let path = link.filePath {
                    openWindow(id: WindowID.agentView, value: AgentViewWindowID(agentID: agent.id, filePath: path))
                } else {
                    handleChatNavigation(.agent(agent, showsSettings: false))
                }
            }
        case let .thread(id):
            Task {
                guard let thread = try? await pi.chat.loadThread(id: id),
                      !Task.isCancelled, agentNavigationID == request, mainWindowNavigation.navigationGeneration == generation else { return }
                mainWindowNavigation.dismissSettingsModal()
                mainWindowNavigation.dismissSettings()
                openFullScreenChatThread(ChatThreadSummary(id: thread.id, title: thread.title, updatedAt: .now))
            }
        case let .newChat(prompt):
            mainWindowNavigation.dismissSettingsModal()
            mainWindowNavigation.dismissSettings()
            restoreFullScreenChatPresentation()
            chatCoordinator.sendInNewDockedChat(prompt, showDockedSidebar: false)
            mainWindowNavigation.recordNavigation(to: currentChatLocation)
        }
    }
}
