import DahliaDomain
import DahliaFoundation
import SwiftUI

package extension ContentView {
    var chatNavigationObservation: some View {
        Color.clear
            .onChange(of: chatCoordinator.dockedSessionID) { recordVisibleChatSession() }
            .onChange(of: chatCoordinator.dockedSession.backendThreadID) { bindVisibleChatThread() }
    }

}

package extension ContentView {
    var isShowingFullScreenChat: Bool {
        mainWindowNavigation.section == .chat
    }

    /// The chat section shows Dahlia's own chat, not an Omnigent session; only then does the docked chat follow it.
    var isShowingDahliaChat: Bool {
        isShowingFullScreenChat && omnigentSessionID == nil
    }

    /// The agent whose current thread the main area shows, so its panel takes the side frame.
    var shownAgent: AgentRecord? {
        isShowingDahliaChat ? agents.agent(currentThread: chatCoordinator.dockedSession.backendThreadID) : nil
    }

    func openBotThread(_ agent: AgentRecord, tab: DahliaBotPanelModel.Tab? = nil) {
        let request = UUID()
        agentNavigationID = request
        let origin = mainWindowNavigation.currentLocation
        Task {
            guard let id = try? await pi.chat.botThread(agent.id) else { return }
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
                windowOpener.openMainWindow()
            }
        }
    }

    var omnigentSessionID: String? {
        mainWindowNavigation.shownOmnigentSessionID(for: workspaceAISettings.omnigentConnectionID)
    }

    func openOmnigentSession(_ id: String) {
        guard let connectionID = workspaceAISettings.omnigentConnectionID else { return }
        mainWindowNavigation.recordNavigation(to: .omnigentSession(connectionID: connectionID, sessionID: id))
        restoreOmnigentPresentation()
    }

    /// Like the full-screen chat, without moving the docked chat into the main area.
    func restoreOmnigentPresentation() {
        dismissChatConfiguration()
        isSidebarVisible = true
        sidebarViewModel.clearMeetingSelection()
    }

    /// Recording and calendar entry points switch to the meetings section without naming a location; the history records
    /// what the section shows, so going back returns to the screen that was shown before.
    func recordShownMeetingsLocation() {
        guard mainWindowNavigation.currentLocation.section != .meetings else { return }
        let location: MainWindowLocation = if let draftMeeting = viewModel.details.draftMeeting {
            .meetingDraft(draftMeeting, noteText: viewModel.notes.text)
        } else if isShowingUnprocessedRecordings {
            .unprocessedRecordings
        } else if let meetingID = sidebarViewModel.selectedMeetingId ?? viewModel.details.currentMeetingId {
            .meeting(meetingID)
        } else {
            .upcomingSchedule
        }
        mainWindowNavigation.recordNavigation(to: location)
    }

    func syncDraftNavigation() {
        guard let draftMeeting = viewModel.details.draftMeeting else { return }
        mainWindowNavigation.updateDraftNavigation(draftMeeting, noteText: viewModel.notes.text)
    }

    func toggleSidebar() {
        isSidebarVisible.toggle()
    }

    func toggleChat() {
        if chatCoordinator.isDockedVisible {
            chatCoordinator.showsHistory = false
            dismissChatConfiguration()
            chatCoordinator.hideDocked()
        } else {
            chatCoordinator.showDocked()
        }
    }

    /// An Omnigent session in the main area stays there while the hidden docked chat changes.
    func recordVisibleChatSession() {
        guard isShowingDahliaChat else { return }
        mainWindowNavigation.recordNavigation(to: currentChatLocation)
    }

    func bindVisibleChatThread() {
        guard isShowingDahliaChat, let threadID = chatCoordinator.dockedSession.backendThreadID else { return }
        mainWindowNavigation.bindCurrentChatThread(accountID: chatCoordinator.dockedSession.accountID, threadID: threadID)
    }

    var currentChatLocation: MainWindowLocation {
        chatCoordinator.dockedLocation
    }

    func showFullScreenChat() {
        mainWindowNavigation.recordNavigation(to: currentChatLocation)
        restoreFullScreenChatPresentation()
    }

    func restoreFullScreenChatPresentation() {
        // The side panel's picker overlay is hidden in full screen, which anchors its own.
        dismissChatConfiguration()
        isSidebarVisible = true
        chatCoordinator.enterFullScreen(workspaceID: sidebarViewModel.currentWorkspace?.id)
        sidebarViewModel.clearMeetingSelection()
    }

    func startNewFullScreenChat() {
        mainWindowNavigation.recordNavigation(to: .chat)
        restoreFullScreenChatPresentation()
        chatCoordinator.showsHistory = false
        dismissChatConfiguration()
        chatCoordinator.newDockedChat(showDockedSidebar: false)
    }

    func openFullScreenChatThread(_ thread: ChatThreadSummary) {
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

    func dismissChatConfiguration() {
        isShowingChatConfiguration = false
    }

    func showSearch() {
        searchModel.present(using: sidebarViewModel)
    }

    func openSearchMeeting(_ id: UUID) {
        guard viewModel.canChangeDisplayedMeeting else { return }
        let wasShowingFullScreenChat = isShowingFullScreenChat
        mainWindowNavigation.showMeetings()
        isShowingUnprocessedRecordings = false
        sidebarViewModel.selectMeeting(id)
        mainWindowNavigation.recordMeetingActivationFromChat(id, isShowingChat: wasShowingFullScreenChat)
    }

    func openSearchScreenshot(_ result: ScreenshotSearchResult) {
        guard viewModel.canChangeDisplayedMeeting else { return }
        viewModel.requestOpenScreenshotID = result.id
        openSearchMeeting(result.meetingID)
    }

    func openSearchProject(_ id: UUID) {
        openProjectDetail(id)
    }

    func handleMeetingSidebarProjectAction(_ id: UUID, _ intent: ProjectNavigationIntent) {
        guard let project = sidebarViewModel.allProjectItems.first(where: { $0.projectId == id }) else { return }
        switch intent {
        case .edit:
            presentProjectEditor(project)
        case .delete:
            projectPendingDeletion = project
        }
    }

    func openDetachedChat(_ sessionID: ChatSessionID) {
        openWindow(id: WindowID.chat, value: sessionID)
    }

    func syncChatContext() {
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

        let draftMeeting = viewModel.details.draftMeeting
        chatCoordinator.updateCurrentContext(
            workspaceID: sidebarViewModel.currentWorkspace?.id,
            meetingID: draftMeeting == nil
                ? sidebarViewModel.selectedMeetingId ?? viewModel.details.currentMeetingId
                : nil,
            draftMeeting: draftMeeting,
            dbQueue: sidebarViewModel.dbQueue
        )
    }
}
