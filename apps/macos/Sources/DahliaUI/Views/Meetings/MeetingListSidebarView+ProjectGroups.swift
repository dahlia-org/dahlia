import DahliaDomain
import DahliaFoundation
import SwiftUI

extension MeetingListSidebarView {
    var needsProjectMeetingProjection: Bool {
        mainWindowNavigation.meetingSidebarDisplayMode == .byProject
            || !mainWindowNavigation.pinnedProjectIDs(workspaceId: sidebarViewModel.currentWorkspace?.id).isEmpty
    }

    var primarySectionExpanded: Bool {
        mainWindowNavigation.meetingSidebarDisplayMode == .chronological
            ? isRecentSectionExpanded
            : isProjectSectionExpanded
    }

    var hasExpandedContent: Bool {
        mainWindowNavigation.meetingSidebarDisplayMode == .chronological
            ? isRecentSectionExpanded
            : isProjectSectionExpanded || isRecentSectionExpanded
    }

    func togglePrimarySection() {
        if mainWindowNavigation.meetingSidebarDisplayMode == .chronological {
            isRecentSectionExpanded.toggle()
        } else {
            isProjectSectionExpanded.toggle()
        }
    }

    var pinnedProjectGroups: [MeetingProjectGroup] {
        let groups = Dictionary(uniqueKeysWithValues: sidebarViewModel.projectMeetingGroups.compactMap { group in
            group.project.map { ($0.projectId, group) }
        })
        let pinnedGroups = mainWindowNavigation.pinnedProjectIDs(workspaceId: sidebarViewModel.currentWorkspace?.id).compactMap { groups[$0] }
        guard mainWindowNavigation.meetingSidebarDisplayMode == .chronological else { return pinnedGroups }
        return Self.limitMeetingCount(
            in: pinnedGroups,
            to: max(SidebarViewModel.maximumVisibleMeetings - sidebarViewModel.displayedMeetingItems.count, 0)
        )
    }

    package static func limitMeetingCount(
        in groups: [MeetingProjectGroup],
        to maximumCount: Int
    ) -> [MeetingProjectGroup] {
        var remainingCount = max(maximumCount, 0)
        return groups.map { group in
            let meetings = Array(group.meetings.prefix(remainingCount))
            remainingCount -= meetings.count
            guard meetings.count < group.meetings.count else { return group }
            return MeetingProjectGroup(
                key: group.key,
                project: group.project,
                meetings: meetings,
                hasMore: false,
                isLoadingMore: group.isLoadingMore,
                loadError: group.loadError,
                isLimited: true
            )
        }
    }

    package static func containsMeeting(_ meetingID: UUID, in groups: [MeetingProjectGroup]) -> Bool {
        groups.contains { group in
            group.meetings.contains { $0.meetingId == meetingID }
        }
    }

    var unpinnedProjectGroups: [MeetingProjectGroup] {
        let pinnedIDs = Set(mainWindowNavigation.pinnedProjectIDs(workspaceId: sidebarViewModel.currentWorkspace?.id))
        return sidebarViewModel.projectMeetingGroups.filter { group in
            group.project.map { !pinnedIDs.contains($0.projectId) } ?? false
        }
    }

    var unassignedProjectGroup: MeetingProjectGroup? {
        sidebarViewModel.projectMeetingGroups.first { $0.key == .unassigned }
    }

    var meetingListLimitMessage: String? {
        guard sidebarViewModel.isDisplayedMeetingListLimited else { return nil }
        return sidebarViewModel.isSearchingMeetings
            ? L10n.refineMeetingSearch
            : L10n.searchForOlderMeetings
    }

    var selectedMeetingOutsideVisibleItems: MeetingSidebarItem? {
        guard let item = sidebarViewModel.selectedMeetingOutsideDisplayedItems else { return nil }
        guard !Self.containsMeeting(item.meetingId, in: pinnedProjectGroups) else { return nil }
        if mainWindowNavigation.meetingSidebarDisplayMode == .byProject,
           Self.containsMeeting(item.meetingId, in: sidebarViewModel.projectMeetingGroups) {
            return nil
        }
        return item
    }

}
