import Foundation

package struct MeetingProjectProjection: Equatable, Sendable {
    package let itemsByKey: [MeetingProjectKey: [MeetingSidebarItem]]
    package let hasMoreKeys: Set<MeetingProjectKey>
    package let truncatedKeys: Set<MeetingProjectKey>
    package let isLimited: Bool
    package let unassignedMeetingCount: Int

    package init(
        itemsByKey: [MeetingProjectKey: [MeetingSidebarItem]],
        hasMoreKeys: Set<MeetingProjectKey>,
        truncatedKeys: Set<MeetingProjectKey>,
        isLimited: Bool,
        unassignedMeetingCount: Int
    ) {
        self.itemsByKey = itemsByKey
        self.hasMoreKeys = hasMoreKeys
        self.truncatedKeys = truncatedKeys
        self.isLimited = isLimited
        self.unassignedMeetingCount = unassignedMeetingCount
    }
}
