import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct MeetingListSidebarView: View {
    @Environment(WorkspaceAISettingsModel.self) private var workspaceAISettings
    @Bindable var viewModel: RecordingStore
    package var updateController: any AppUpdating
    package var sidebarViewModel: SidebarViewModel
    @Bindable var mainWindowNavigation: MainWindowNavigation
    package let recordingCoordinator: MeetingLaunchCoordinator
    package var chatCoordinator: ChatCoordinator
    package let isShowingUpcomingSchedule: Bool
    package let onShowUpcomingSchedule: () -> Void
    package let isShowingChat: Bool
    package let onNewChat: () -> Void
    package let onOpenChatThread: (ChatThreadSummary) -> Void
    package let agents: AgentsModel
    package let onOpenBot: (AgentRecord) -> Void
    package let omnigentSessionID: String?
    package let onOpenOmnigentSession: (String) -> Void
    package let onShowUnprocessedRecordings: () -> Void
    package let onCreateProject: () -> Void
    package let onOpenProject: (UUID, ProjectNavigationIntent) -> Void

    @State private var renderedMeetingSelection: Set<UUID> = []
    @State var editingMeetingId: UUID?
    @State var editingMeetingName = ""
    @State var pendingDeletion: MeetingDeletionRequest?
    @State private var expandedProjectKeys: Set<MeetingProjectKey> = []
    @State private var collapsedPinnedProjectKeys: Set<MeetingProjectKey> = []
    @State private var collapsedDateGroupIDs: Set<String> = []
    @State private var isPinnedSectionExpanded = true
    @State var isProjectSectionExpanded = true
    @State var isRecentSectionExpanded = true
    @State private var isSettledExpanded = false
    @State private var chatSelection = MainSidebarChatSelection()
    @FocusState var isRenameFieldFocused: Bool
    @Preference(UIPreferenceKeys.meetingSidebarRowStyle)
    private var rowStyleRawValue = MeetingSidebarRowStyle.standard.rawValue

    private var canEdit: Bool { sidebarViewModel.canEditCurrentWorkspace }

    private var meetingSelection: Binding<Set<UUID>> {
        Binding(
            get: { renderedMeetingSelection },
            set: { selection in
                guard viewModel.canChangeDisplayedMeeting else { return }
                renderedMeetingSelection = selection
                sidebarViewModel.selectedMeetingIds = selection
                recordMeetingActivationFromChat(selection)
            }
        )
    }

    package var body: some View {
        VStack(spacing: 0) {
            MainSidebarNavigationView(
                selectedTab: sidebarTab,
                onSelectTab: { mainWindowNavigation.sidebarTab = $0 },
                onCreateMeeting: recordingCoordinator.createDraftMeeting,
                canCreateMeeting: canEdit && !viewModel.isRecordingStartPending && !viewModel.isFinalizingRecording,
                canStartQuickRecording: recordingCoordinator.canStartNewMeeting,
                onStartQuickRecording: recordingCoordinator.startQuickRecording,
                canCreateProject: canEdit,
                onCreateProject: onCreateProject,
                onNewChat: onNewChat
            )
            if sidebarTab == .chat {
                List {
                    MainSidebarBotsSection(coordinator: chatCoordinator, agents: agents, isShowingChat: isShowingChat, onOpen: onOpenBot)
                    MainSidebarChatHistorySection(
                        coordinator: chatCoordinator,
                        sidebarViewModel: sidebarViewModel,
                        isShowingChat: isShowingChat,
                        selection: $chatSelection,
                        onNewChat: onNewChat,
                        onOpenThread: onOpenChatThread
                    )
                    let aiSettings = workspaceAISettings
                    if let connectionID = aiSettings.omnigentConnectionID {
                        MainSidebarOmnigentSection(
                            connectionID: connectionID,
                            selectedSessionID: omnigentSessionID,
                            onOpen: onOpenOmnigentSession
                        )
                        .id(connectionID)
                    }
                    if isSettledExpanded { settledSection }
                }
                .listStyle(.sidebar)
                .contentMargins(.trailing, 12, for: .scrollContent)
                .scrollContentBackground(.hidden)
                // Collapsed, the Settled header waits against the footer, outside the scrolling list.
                if !isSettledExpanded {
                    settledSection
                        .padding(.leading, 18)
                        .padding(.trailing, 22)
                        .padding(.bottom, 4)
                }
            } else {
                meetingList
            }

            MainSidebarBottomArea(
                viewModel: viewModel,
                sidebarViewModel: sidebarViewModel,
                recordingCoordinator: recordingCoordinator,
                updateController: updateController,
                onShowUnprocessedRecordings: onShowUnprocessedRecordings
            )
        }
        .font(.dahliaBody)
        .foregroundStyle(DahliaDesign.sidebarPrimaryTextColor)
        .onDeleteCommand {
            // Only tabs that list meetings show the selection being deleted.
            guard canEdit, sidebarTab == .meetings || sidebarTab == .projects else { return }
            requestDeletion(of: sidebarViewModel.selectedMeetingIds)
        }
        .onAppear {
            renderedMeetingSelection = sidebarViewModel.selectedMeetingIds
            sidebarViewModel.setProjectMeetingProjectionNeeded(needsProjectMeetingProjection)
        }
        .onDisappear {
            sidebarViewModel.setProjectMeetingProjectionNeeded(false)
        }
        .onChange(of: sidebarViewModel.selectedMeetingIds) { _, selection in
            renderedMeetingSelection = selection
        }
        .onChange(of: mainWindowNavigation.meetingSidebarDisplayMode) {
            sidebarViewModel.cancelProjectMeetingPageLoads()
        }
        .onChange(of: needsProjectMeetingProjection) { _, isNeeded in
            sidebarViewModel.setProjectMeetingProjectionNeeded(isNeeded)
        }
        .meetingDeletionConfirmation(request: $pendingDeletion) { meetingIds in
            sidebarViewModel.deleteMeetings(ids: meetingIds)
        }
    }

    private var sidebarTab: MainSidebarTab { mainWindowNavigation.sidebarTab }

    private var settledSection: some View {
        MainSidebarSettledSection(
            coordinator: chatCoordinator, isShowingChat: isShowingChat, isExpanded: $isSettledExpanded,
            selection: $chatSelection, onOpenThread: onOpenChatThread
        )
    }

    private var upcomingEventsSection: some View {
        MainSidebarUpcomingEventsSection(
            isShowingSchedule: isShowingUpcomingSchedule,
            canChangeDisplayedMeeting: viewModel.canChangeDisplayedMeeting,
            openDraftEventID: viewModel.details.draftMeeting?.linkedCalendarEvent?.displayID,
            onSelectEvent: recordingCoordinator.openCalendarEvent,
            onShowSchedule: onShowUpcomingSchedule,
            canStartRecording: recordingCoordinator.canStartNewMeeting,
            onJoinEvent: recordingCoordinator.joinCalendarEventAndStartRecording,
            onOpenMeetingLink: recordingCoordinator.openMeetingLink
        )
    }

    private var meetingList: some View {
        List(selection: meetingSelection) {
            if sidebarTab == .meetings {
                upcomingEventsSection
            }

            if !pinnedProjectGroups.isEmpty {
                MeetingSidebarListGroupLabel(
                    title: L10n.pinned,
                    isExpanded: isPinnedSectionExpanded,
                    onToggleExpansion: { isPinnedSectionExpanded.toggle() }
                )
                if isPinnedSectionExpanded {
                    ForEach(pinnedProjectGroups) { group in
                        projectSection(group, isPinned: true)
                    }
                }
            }

            MeetingSidebarHeader(
                title: mainWindowNavigation.meetingSidebarDisplayMode == .chronological ? L10n.recent : L10n.project,
                isExpanded: primarySectionExpanded,
                onToggleExpansion: togglePrimarySection,
                addButtonTitle: mainWindowNavigation.meetingSidebarDisplayMode == .byProject ? L10n.newProject : nil,
                canAdd: canEdit,
                onAdd: onCreateProject
            )
            .listRowSeparator(.hidden)

            if mainWindowNavigation.meetingSidebarDisplayMode == .chronological,
               isRecentSectionExpanded {
                if let selectedMeeting = selectedMeetingOutsideVisibleItems {
                    Section {
                        meetingRow(selectedMeeting)
                    } header: {
                        Text(sidebarViewModel.isSearchingMeetings ? L10n.selectedMeetingOutsideResults : L10n.selectedMeeting)
                            .font(.dahliaSectionHeader)
                    }
                }

                ForEach(sidebarViewModel.displayedMeetingGroups) { group in
                    MeetingSidebarListGroupLabel(
                        title: group.title,
                        isExpanded: !collapsedDateGroupIDs.contains(group.id),
                        onToggleExpansion: { collapsedDateGroupIDs.toggle(group.id) }
                    )
                    if !collapsedDateGroupIDs.contains(group.id) {
                        ForEach(group.meetings) { item in
                            meetingRow(item)
                        }
                    }
                }

                MeetingListPaginationRow(
                    error: sidebarViewModel.displayedMeetingListLoadError,
                    hasItems: !sidebarViewModel.displayedMeetingItems.isEmpty,
                    isLoadingMore: sidebarViewModel.isDisplayedMeetingListLoadingMore,
                    hasMore: sidebarViewModel.hasMoreDisplayedMeetings,
                    limitMessage: meetingListLimitMessage,
                    loadTrigger: """
                    meeting-page-\(sidebarViewModel.meetingSearchCriteria.identity)\
                    -\(sidebarViewModel.displayedMeetingItems.count)
                    """,
                    onRetry: sidebarViewModel.retryDisplayedMeetingLoading,
                    onLoadMore: sidebarViewModel.loadMoreDisplayedMeetings
                )
            } else if mainWindowNavigation.meetingSidebarDisplayMode == .byProject {
                if isProjectSectionExpanded {
                    if let selectedMeeting = selectedMeetingOutsideVisibleItems {
                        Section {
                            meetingRow(selectedMeeting)
                        } header: {
                            Text(sidebarViewModel.isSearchingMeetings ? L10n.selectedMeetingOutsideResults : L10n.selectedMeeting)
                                .font(.dahliaSectionHeader)
                        }
                    }

                    ForEach(unpinnedProjectGroups) { group in
                        projectSection(group, isPinned: false)
                    }
                }

                if let unassignedProjectGroup {
                    MeetingSidebarListGroupLabel(
                        title: L10n.recent,
                        isExpanded: isRecentSectionExpanded,
                        onToggleExpansion: { isRecentSectionExpanded.toggle() }
                    )
                    if isRecentSectionExpanded {
                        projectSection(
                            unassignedProjectGroup,
                            isPinned: false,
                            showsHeader: false,
                            isExpanded: true
                        )
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .contentMargins(.trailing, 12, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .overlay {
            if !hasExpandedContent {
                EmptyView()
            } else if mainWindowNavigation.meetingSidebarDisplayMode == .chronological {
                MeetingListStatusOverlay(
                    isLoaded: sidebarViewModel.isDisplayedMeetingListLoaded,
                    error: sidebarViewModel.displayedMeetingListLoadError,
                    isEmpty: sidebarViewModel.displayedMeetingItems.isEmpty
                        && pinnedProjectGroups.isEmpty,
                    isSearching: sidebarViewModel.isSearchingMeetings,
                    onRetry: sidebarViewModel.retryDisplayedMeetingLoading,
                    onClearSearch: clearSearch
                )
            } else {
                MeetingProjectListStatusOverlay(
                    isLoaded: sidebarViewModel.isProjectMeetingProjectionLoaded
                        && sidebarViewModel.isProjectCatalogLoaded,
                    error: sidebarViewModel.projectMeetingProjectionLoadError
                        ?? (sidebarViewModel.projectCatalogLoadFailed
                            ? L10n.projectCatalogLoadFailedDescription
                            : nil),
                    isEmpty: sidebarViewModel.projectMeetingGroups.isEmpty,
                    onRetry: {
                        sidebarViewModel.retryProjectCatalogLoading()
                        sidebarViewModel.retryProjectMeetingProjection()
                    }
                )
            }
        }
        .contextMenu(forSelectionType: UUID.self) { selection in
            if canEdit, viewModel.canChangeDisplayedMeeting { contextMenu(for: selection) }
        }
        .environment(\.meetingSidebarRowStyle, MeetingSidebarRowStyle.resolved(rawValue: rowStyleRawValue))
    }

    private func meetingRow(_ item: MeetingSidebarItem) -> some View {
        let projectAppearance = item.projectId.map {
            resolvedProjectAppearance($0)
        }
        return MeetingSidebarRow(
            item: item,
            projectTint: projectAppearance?.color.color,
            projectAppearance: projectAppearance,
            showsDateInTimestamp: mainWindowNavigation.meetingSidebarDisplayMode == .byProject,
            searchText: sidebarViewModel.meetingSearchCriteria.text,
            isSelected: renderedMeetingSelection.contains(item.meetingId),
            isActiveRecording: item.meetingId == viewModel.recordingMeetingId,
            isEditing: editingMeetingId == item.meetingId,
            editingName: $editingMeetingName,
            isFocused: $isRenameFieldFocused,
            onCommitRename: commitRename,
            onCancelRename: cancelRename
        )
        .tag(item.meetingId)
        .disabled(!viewModel.canChangeDisplayedMeeting)
        .accessibilityAction(named: Text(L10n.open)) {
            selectMeeting(item.meetingId)
        }
    }

    private func projectSection(
        _ group: MeetingProjectGroup,
        isPinned: Bool,
        showsHeader: Bool = true,
        isExpanded: Bool? = nil
    ) -> some View {
        MeetingSidebarProjectSection(
            group: group,
            showsHeader: showsHeader,
            projectAppearance: group.project.map {
                resolvedProjectAppearance($0.projectId)
            } ?? .default,
            isPinned: isPinned,
            isExpanded: isExpanded ?? projectGroupIsExpanded(group.key),
            canEditProject: canEdit,
            canCreateMeeting: canEdit && !viewModel.isRecordingStartPending && !viewModel.isFinalizingRecording,
            canSelectMeeting: viewModel.canChangeDisplayedMeeting,
            showsMeetingDate: mainWindowNavigation.meetingSidebarDisplayMode == .byProject,
            selectedMeetingIDs: renderedMeetingSelection,
            activeRecordingID: viewModel.recordingMeetingId,
            editingMeetingId: editingMeetingId,
            editingMeetingName: $editingMeetingName,
            isRenameFieldFocused: $isRenameFieldFocused,
            onCommitRename: commitRename,
            onCancelRename: cancelRename,
            onToggleExpansion: { toggleProjectGroupExpansion(group.key) },
            allowsListSelection: !isPinned
                || mainWindowNavigation.meetingSidebarDisplayMode == .byProject,
            onSelectMeeting: selectMeeting,
            onOpenProject: onOpenProject,
            onTogglePin: { mainWindowNavigation.toggleProjectPin($0, workspaceId: sidebarViewModel.currentWorkspace?.id) },
            onCreateMeeting: recordingCoordinator.createDraftMeeting,
            onLoadMore: sidebarViewModel.loadMoreProjectMeetings
        )
    }

    private func resolvedProjectAppearance(_ projectId: UUID) -> ProjectAppearance {
        mainWindowNavigation.projectAppearance(
            for: projectId,
            in: sidebarViewModel.projectItemsByID,
            workspaceId: sidebarViewModel.currentWorkspace?.id
        )
    }

    private func projectGroupIsExpanded(_ key: MeetingProjectKey) -> Bool {
        guard mainWindowNavigation.meetingSidebarDisplayMode == .byProject else {
            return !collapsedPinnedProjectKeys.contains(key)
        }
        return expandedProjectKeys.contains(key)
    }

    private func toggleProjectGroupExpansion(_ key: MeetingProjectKey) {
        guard mainWindowNavigation.meetingSidebarDisplayMode == .byProject else {
            collapsedPinnedProjectKeys.toggle(key)
            return
        }
        expandedProjectKeys.toggle(key)
    }

}
