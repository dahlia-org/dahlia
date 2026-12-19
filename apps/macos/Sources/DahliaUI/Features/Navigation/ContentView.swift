import DahliaDomain
import DahliaFoundation
import SwiftUI

/// ミーティング一覧サイドバーと詳細ビューを構成するルートビュー。
package struct ContentView: View {
    @Environment(WorkspaceAISettingsModel.self) var workspaceAISettings
    @Environment(MainWindowOpener.self) var windowOpener
    @Bindable var viewModel: RecordingStore
    package var updateController: any AppUpdating
    package var sidebarViewModel: SidebarViewModel
    package let recordingCoordinator: MeetingLaunchCoordinator
    @Bindable var chatCoordinator: ChatCoordinator
    @Bindable var mainWindowNavigation: MainWindowNavigation
    package let appDatabase: AppDatabaseManager?
    package var workspaceManagementModel: WorkspaceManagementModel
    package var onSelectWorkspace: (WorkspaceRecord) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.openWindow) var openWindow
    @State var isSidebarVisible = true
    @State var isShowingUnprocessedRecordings = false
    @State var isShowingChatConfiguration = false
    /// An agent's side panel beside its thread; the user's choice holds while the window is open.
    @State var isBotPanelVisible = true
    @State var inboxModel: AgentInboxModel
    @State var botPanel: DahliaBotPanelModel
    @State var agentNavigationID = UUID()
    @State var agents: AgentsModel
    @State var selectedDetailTab: DetailTab = .summary
    @State var searchModel: MainSearchModel
    @State var projectEditorRequest: ProjectEditorRequest?
    @State var projectPendingDeletion: ProjectOverviewItem?
    @State var expandedScreenshot: ExpandedScreenshotPresentation?
    @State var isSummaryGenerationConfirmationPresented = false

    package let pi: PiApplicationServices

    package init(
        pi: PiApplicationServices,
        viewModel: RecordingStore,
        updateController: any AppUpdating,
        sidebarViewModel: SidebarViewModel,
        recordingCoordinator: MeetingLaunchCoordinator,
        chatCoordinator: ChatCoordinator,
        mainWindowNavigation: MainWindowNavigation,
        appDatabase: AppDatabaseManager?,
        workspaceManagementModel: WorkspaceManagementModel,
        onSelectWorkspace: @escaping (WorkspaceRecord) -> Void = { _ in }
    ) {
        self.pi = pi
        _inboxModel = State(initialValue: AgentInboxModel(service: pi.chat))
        _botPanel = State(initialValue: DahliaBotPanelModel(service: pi.chat, runtime: pi.runtime, onOpenThread: mainWindowNavigation.openThread))
        _agents = State(initialValue: AgentsModel(service: pi.chat, workspaces: { workspaceManagementModel.workspaces }))
        self.viewModel = viewModel
        self.updateController = updateController
        self.sidebarViewModel = sidebarViewModel
        self.recordingCoordinator = recordingCoordinator
        self.chatCoordinator = chatCoordinator
        self.mainWindowNavigation = mainWindowNavigation
        self.appDatabase = appDatabase
        self.workspaceManagementModel = workspaceManagementModel
        self.onSelectWorkspace = onSelectWorkspace
        _searchModel = State(initialValue: MainSearchModel(
            settings: viewModel.settings,
            contentProvider: viewModel.screenshotCapture.contentProvider
        ))
    }

}

package extension ContentView {
    @discardableResult
    static func returnToCalendarSchedule(
        viewModel: RecordingStore,
        sidebarViewModel: SidebarViewModel,
        navigation: MainWindowNavigation
    ) -> Bool {
        guard viewModel.canChangeDisplayedMeeting else { return false }
        navigation.recordNavigation(to: .upcomingSchedule)
        navigation.showMeetings()
        viewModel.details.clearCurrentMeeting()
        sidebarViewModel.clearMeetingSelection()
        return true
    }

    @discardableResult
    static func showUnprocessedRecordings(
        viewModel: RecordingStore,
        sidebarViewModel: SidebarViewModel,
        navigation: MainWindowNavigation
    ) -> Bool {
        guard viewModel.canChangeDisplayedMeeting else { return false }
        navigation.openUnprocessedRecordings()
        viewModel.details.clearCurrentMeeting()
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
