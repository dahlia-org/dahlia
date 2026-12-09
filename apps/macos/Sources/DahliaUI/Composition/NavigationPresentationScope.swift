import DahliaAI
import DahliaCalendar
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts

@MainActor
package struct NavigationPresentationScope {
    package let sidebarViewModel: SidebarViewModel
    package let chatCoordinator: ChatCoordinator
    package let workspaceManagementModel: WorkspaceManagementModel
    package let mainWindowNavigation: MainWindowNavigation
    package let windowOpener: MainWindowOpener
    package let updater: any AppUpdating
    package let startup: AppStartupModel
    package let helpTimeline: DahliaWindowHeaderHelpTimeline
    package let recordingNotificationFeedback: MeetingNotificationFeedback

    package init(
        sidebarViewModel: SidebarViewModel,
        chatCoordinator: ChatCoordinator,
        workspaceManagementModel: WorkspaceManagementModel,
        mainWindowNavigation: MainWindowNavigation,
        windowOpener: MainWindowOpener,
        updater: any AppUpdating,
        startup: AppStartupModel,
        helpTimeline: DahliaWindowHeaderHelpTimeline,
        recordingNotificationFeedback: MeetingNotificationFeedback
    ) {
        self.sidebarViewModel = sidebarViewModel
        self.chatCoordinator = chatCoordinator
        self.workspaceManagementModel = workspaceManagementModel
        self.mainWindowNavigation = mainWindowNavigation
        self.windowOpener = windowOpener
        self.updater = updater
        self.startup = startup
        self.helpTimeline = helpTimeline
        self.recordingNotificationFeedback = recordingNotificationFeedback
    }
}
