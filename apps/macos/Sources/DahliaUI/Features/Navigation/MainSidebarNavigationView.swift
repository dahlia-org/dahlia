import DahliaFoundation
import SwiftUI

package struct MainSidebarNavigationView: View {
    package let selectedTab: MainSidebarTab
    package let onSelectTab: (MainSidebarTab) -> Void
    package let onCreateMeeting: () -> Void
    package let canCreateMeeting: Bool
    package let canStartQuickRecording: Bool
    package let onStartQuickRecording: () -> Void
    package let canCreateProject: Bool
    package let onCreateProject: () -> Void
    package let onOpenInbox: () -> Void
    package let inboxCount: Int
    package let isShowingInbox: Bool

    package var body: some View {
        VStack(spacing: 2) {
            IconTabBar(
                tabs: MainSidebarTab.allCases,
                selection: selectedTab,
                title: \.title,
                systemImage: \.systemImage,
                shortcutKey: \.shortcutKey,
                onSelect: onSelectTab
            )
            .padding(.horizontal, -6) // Line the button highlights up with the row highlights below.
            .padding(.bottom, 6)

            switch selectedTab {
            case .meetings:
                MainSidebarMeetingNavigationRow(
                    canCreateMeeting: canCreateMeeting,
                    canStartQuickRecording: canStartQuickRecording,
                    onCreateMeeting: onCreateMeeting,
                    onStartQuickRecording: onStartQuickRecording
                )

            case .projects:
                Button(action: onCreateProject) {
                    MainSidebarNavigationLabel(title: L10n.newProject, systemImage: "folder.badge.plus")
                }
                .buttonStyle(.plain)
                .disabled(!canCreateProject)
                .help(L10n.newProject)

            case .chat:
                Button(action: onOpenInbox) {
                    MainSidebarNavigationLabel(
                        title: L10n.agentBotInboxTab, systemImage: "tray", badgeCount: inboxCount, isSelected: isShowingInbox
                    )
                }
                .buttonStyle(.plain)
                .help(L10n.agentBotInboxTab)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, DahliaDesign.sidebarNavigationVerticalPadding)
    }

    package init(
        selectedTab: MainSidebarTab,
        onSelectTab: @escaping (MainSidebarTab) -> Void,
        onCreateMeeting: @escaping () -> Void,
        canCreateMeeting: Bool,
        canStartQuickRecording: Bool,
        onStartQuickRecording: @escaping () -> Void,
        canCreateProject: Bool,
        onCreateProject: @escaping () -> Void,
        onOpenInbox: @escaping () -> Void,
        inboxCount: Int,
        isShowingInbox: Bool
    ) {
        self.selectedTab = selectedTab
        self.onSelectTab = onSelectTab
        self.onCreateMeeting = onCreateMeeting
        self.canCreateMeeting = canCreateMeeting
        self.canStartQuickRecording = canStartQuickRecording
        self.onStartQuickRecording = onStartQuickRecording
        self.canCreateProject = canCreateProject
        self.onCreateProject = onCreateProject
        self.onOpenInbox = onOpenInbox
        self.inboxCount = inboxCount
        self.isShowingInbox = isShowingInbox
    }
}
