import DahliaDomain
import DahliaFoundation
import Foundation

package struct MeetingProjectGroup: Identifiable, Equatable, Sendable {
    package let key: MeetingProjectKey
    package let project: ProjectOverviewItem?
    package let meetings: [MeetingSidebarItem]
    package let hasMore: Bool
    package let isLoadingMore: Bool
    package let loadError: String?
    package let isLimited: Bool

    package var id: MeetingProjectKey { key }

    package init(
        key: MeetingProjectKey,
        project: ProjectOverviewItem? = nil,
        meetings: [MeetingSidebarItem],
        hasMore: Bool,
        isLoadingMore: Bool,
        loadError: String? = nil,
        isLimited: Bool
    ) {
        self.key = key
        self.project = project
        self.meetings = meetings
        self.hasMore = hasMore
        self.isLoadingMore = isLoadingMore
        self.loadError = loadError
        self.isLimited = isLimited
    }
}
