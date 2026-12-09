import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ChatSidebarView: View {
    @Preference(UIPreferenceKeys.chatContentWidth) private var chatContentWidth = ContentWidth.chatDefault
    @Bindable var coordinator: ChatCoordinator
    @Bindable var sidebarViewModel: SidebarViewModel
    @Binding var showsHistory: Bool
    @Binding var showsConfiguration: Bool
    package let isFullScreen: Bool
    package var headerLeadingInset: CGFloat = 0
    package let onShowFullScreen: (() -> Void)?
    package let onOpenDetachedSession: (ChatSessionID) -> Void
    /// The full-screen chat leaves room for the window's side panel toggle while the agent's panel is hidden.
    package var reservesPanelToggle = false
    /// The agent whose thread this is.
    package var agent: AgentRecord?

    package var body: some View {
        ChatView(
            session: coordinator.dockedSession,
            coordinator: coordinator,
            sidebarViewModel: sidebarViewModel,
            meetingReferences: sidebarViewModel.meetingReferences,
            meetingCatalogWorkspaceID: sidebarViewModel.currentWorkspace?.id,
            isMeetingCatalogLoaded: sidebarViewModel.isMeetingCatalogLoaded,
            showsHistory: $showsHistory,
            configurationPresentation: isFullScreen ? nil : $showsConfiguration,
            onNewChat: startNewChat,
            onOpenHistory: openHistory,
            onShowFullScreen: onShowFullScreen,
            reservesSidebarToggle: !isFullScreen || reservesPanelToggle,
            reservesWindowControls: false,
            headerLeadingInset: headerLeadingInset,
            contentMaxWidth: isFullScreen ? chatContentWidth.maxWidth : nil,
            isSidePanel: !isFullScreen,
            showsNewChatButton: !isFullScreen,
            agent: agent
        )
        .task(id: sidebarViewModel.currentWorkspace?.id) {
            sidebarViewModel.loadMeetingReferencesIfNeeded()
        }
    }

    private func startNewChat() {
        showsConfiguration = false
        coordinator.newDockedChat(showDockedSidebar: !isFullScreen)
    }

    private func openHistory(_ thread: ChatThreadSummary) {
        Task {
            let id = await coordinator.openHistoryThread(thread, showDockedSidebar: !isFullScreen)
            if coordinator.detachedSessionIDs.contains(id) {
                onOpenDetachedSession(id)
            }
        }
    }

}
