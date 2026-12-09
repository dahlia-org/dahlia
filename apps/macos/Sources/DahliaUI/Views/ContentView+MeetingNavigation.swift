import DahliaDomain
import DahliaFoundation
import SwiftUI

package extension ContentView {
    var isShowingUpcomingSchedule: Bool {
        mainWindowNavigation.section == .meetings
            && sidebarViewModel.selectedMeetingIds.isEmpty
            && !viewModel.details.hasDraftMeeting
            && viewModel.details.currentMeetingId == nil
            && !isShowingUnprocessedRecordings
    }

    var canGoBack: Bool {
        mainWindowNavigation.canGoBack && canNavigateHistory
    }

    var canGoForward: Bool { mainWindowNavigation.canGoForward && canNavigateHistory }

    var hasMeetingDetail: Bool { viewModel.details.hasDraftMeeting || viewModel.details.currentMeetingId != nil }

    var canLoadSelectedMeeting: Bool {
        Self.canLoadMeetingSelection(
            isRecordingStartPending: viewModel.isRecordingStartPending,
            isFinalizingRecording: viewModel.isFinalizingRecording
        )
    }

    var canNavigateHistory: Bool {
        viewModel.canChangeDisplayedMeeting
    }

    @ViewBuilder
    var mainDetailHeader: some View {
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
                    meetings: sidebarViewModel.workspaceReads,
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

    var headerMeetingTitle: String? {
        guard mainWindowNavigation.section == .meetings,
              !isShowingFullScreenChat,
              !isShowingUnprocessedRecordings,
              sidebarViewModel.selectedMeetingIds.count <= 1,
              !Self.isMeetingSelectionPending(
                  selectedMeetingID: sidebarViewModel.selectedMeetingId,
                  currentMeetingID: viewModel.details.currentMeetingId
              ) else { return nil }
        if let id = viewModel.details.currentMeetingId {
            guard let meeting = sidebarViewModel.selectedMeetingDetail, meeting.meetingId == id else { return "" }
            return meeting.meetingName
        }
        return viewModel.details.hasDraftMeeting ? viewModel.details.draftMeetingTitle : nil
    }

    var headerProjectID: UUID? {
        if case let .project(id) = mainWindowNavigation.currentLocation { return id }
        return headerMeetingTitle != nil ? viewModel.details.currentProjectId : nil
    }

    @ViewBuilder
    var detailView: some View {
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
            currentMeetingID: viewModel.details.currentMeetingId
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

    func presentSummaryGeneration() {
        isSummaryGenerationConfirmationPresented = true
    }

    @ViewBuilder
    var meetingLoadingPlaceholder: some View {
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

    func returnToCalendarSchedule() {
        guard Self.returnToCalendarSchedule(
            viewModel: viewModel, sidebarViewModel: sidebarViewModel, navigation: mainWindowNavigation
        ) else { return }
        isShowingUnprocessedRecordings = false
    }

    func showUnprocessedRecordings() {
        guard Self.showUnprocessedRecordings(
            viewModel: viewModel, sidebarViewModel: sidebarViewModel, navigation: mainWindowNavigation
        ) else { return }
        isShowingUnprocessedRecordings = true
        Task { await sidebarViewModel.refreshUnprocessedRecordings() }
    }

    func openUnprocessedRecordingsFromSettings(workspaceID: UUID) {
        guard viewModel.canChangeDisplayedMeeting else { return }
        if sidebarViewModel.currentWorkspace?.id != workspaceID {
            guard let workspace = workspaceManagementModel.workspaces.first(where: { $0.id == workspaceID }) else { return }
            onSelectWorkspace(workspace)
            guard sidebarViewModel.currentWorkspace?.id == workspaceID else { return }
        }
        showUnprocessedRecordings()
    }

    func displayUpcomingSchedule() {
        mainWindowNavigation.showMeetings()
        isShowingUnprocessedRecordings = false
        if viewModel.details.hasDraftMeeting || sidebarViewModel.selectedMeetingIds.isEmpty {
            viewModel.details.clearCurrentMeeting()
        }
        sidebarViewModel.clearMeetingSelection()
    }

    func displayUnprocessedRecordings() {
        mainWindowNavigation.showMeetings()
        viewModel.details.clearCurrentMeeting()
        sidebarViewModel.clearMeetingSelection()
        isShowingUnprocessedRecordings = true
        Task { await sidebarViewModel.refreshUnprocessedRecordings() }
    }
}
