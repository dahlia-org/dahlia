import DahliaDomain
import SwiftUI

package struct ChatWindowView: View {
    @Environment(\.dismiss) private var dismiss
    @Preference(UIPreferenceKeys.chatContentWidth) private var chatContentWidth = ContentWidth.chatDefault
    @Bindable var coordinator: ChatCoordinator
    @Bindable var sidebarViewModel: SidebarViewModel
    @Binding private var sessionID: ChatSessionID
    @State private var showsHistory = false

    package init(
        coordinator: ChatCoordinator,
        sidebarViewModel: SidebarViewModel,
        sessionID: Binding<ChatSessionID>
    ) {
        self.coordinator = coordinator
        self.sidebarViewModel = sidebarViewModel
        _sessionID = sessionID
    }

    package var body: some View {
        Group {
            if let session = coordinator.session(for: sessionID) {
                ChatView(
                    session: session,
                    coordinator: coordinator,
                    sidebarViewModel: sidebarViewModel,
                    meetingReferences: sidebarViewModel.meetingReferences,
                    meetingCatalogWorkspaceID: sidebarViewModel.currentWorkspace?.id,
                    isMeetingCatalogLoaded: sidebarViewModel.isMeetingCatalogLoaded,
                    showsHistory: $showsHistory,
                    configurationPresentation: nil,
                    onNewChat: startNewChat,
                    onOpenHistory: openHistory,
                    onShowFullScreen: nil,
                    reservesSidebarToggle: false,
                    reservesWindowControls: true,
                    headerLeadingInset: 0,
                    contentMaxWidth: chatContentWidth.maxWidth
                )
            } else {
                VStack(spacing: 0) {
                    DahliaWindowHeader(reservesWindowControls: true) {
                        Spacer()
                    }
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .task { coordinator.ensureDetachedSession(id: sessionID) }
            }
        }
        .frame(minWidth: 420, minHeight: 360)
        .task(id: sidebarViewModel.currentWorkspace?.id) {
            sidebarViewModel.loadMeetingReferencesIfNeeded()
        }
        .onDisappear {
            coordinator.detachedWindowClosed(sessionID: sessionID)
        }
        .onChange(of: coordinator.detachedSessionIDs) { _, detachedIDs in
            if !detachedIDs.contains(sessionID) { dismiss() }
        }
    }

    package func startNewChat() {
        replaceSession(with: coordinator.newDetachedChat())
    }

    package func openHistory(_ thread: ChatThreadSummary) {
        replaceSession(with: coordinator.selectHistoryThreadInDetachedWindow(thread))
    }

    private func replaceSession(with id: ChatSessionID) {
        guard id != sessionID else { return }
        let previousID = sessionID
        sessionID = id
        coordinator.detachedWindowClosed(sessionID: previousID)
    }
}
