import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// サイドバーの段階表示に必要な情報だけを保持する軽量なミーティング行。
package struct MeetingSidebarItem: Equatable, FetchableRecord, Identifiable, Sendable {
    package var meetingId: UUID
    package var workspaceId: UUID
    package var projectId: UUID?
    package var projectName: String?
    package var meetingName: String
    package var status: MeetingStatus
    package var duration: TimeInterval?
    package var createdAt: Date
    package var recordingStartedAt: Date?
    package var calendarEventTitle: String?
    package var searchMatchContext: MeetingSearchMatchContext?

    package var id: UUID { meetingId }

    package var displayTitle: String {
        meetingName.nilIfBlank ?? L10n.newMeeting
    }

    package var effectiveRecordingStartedAt: Date {
        recordingStartedAt ?? createdAt
    }

    package init(
        meetingId: UUID,
        workspaceId: UUID,
        projectId: UUID?,
        projectName: String?,
        meetingName: String,
        status: MeetingStatus,
        duration: TimeInterval?,
        createdAt: Date,
        recordingStartedAt: Date? = nil,
        calendarEventTitle: String?,
        searchMatchContext: MeetingSearchMatchContext? = nil
    ) {
        self.meetingId = meetingId
        self.workspaceId = workspaceId
        self.projectId = projectId
        self.projectName = projectName
        self.meetingName = meetingName
        self.status = status
        self.duration = duration
        self.createdAt = createdAt
        self.recordingStartedAt = recordingStartedAt
        self.calendarEventTitle = calendarEventTitle
        self.searchMatchContext = searchMatchContext
    }

    package init(detail: MeetingDetailItem) {
        self.init(
            meetingId: detail.meetingId,
            workspaceId: detail.workspaceId,
            projectId: detail.projectId,
            projectName: detail.projectName,
            meetingName: detail.meetingName,
            status: detail.status,
            duration: detail.duration,
            createdAt: detail.createdAt,
            recordingStartedAt: detail.recordingStartedAt,
            calendarEventTitle: detail.calendarEvent?.title
        )
    }

    package init(row: Row) throws {
        meetingId = row["meetingId"]
        workspaceId = row["workspace_id"]
        projectId = row["projectId"]
        projectName = row["projectName"]
        meetingName = row["meetingName"]
        status = row["status"]
        duration = row["duration"]
        createdAt = row["createdAt"]
        recordingStartedAt = row["recordingStartedAt"]
        calendarEventTitle = row["calendarEventTitle"]
        searchMatchContext = nil
    }
}

package struct MeetingSidebarCursor: Equatable, Sendable {
    package let effectiveRecordingStartedAt: Date
    package let meetingId: UUID

    package init(effectiveRecordingStartedAt: Date, meetingId: UUID) {
        self.effectiveRecordingStartedAt = effectiveRecordingStartedAt
        self.meetingId = meetingId
    }

    package init(item: MeetingSidebarItem) {
        effectiveRecordingStartedAt = item.effectiveRecordingStartedAt
        meetingId = item.meetingId
    }
}

package struct MeetingSidebarPage: Equatable, Sendable {
    package let items: [MeetingSidebarItem]
    package let groups: [MeetingDateGroup]
    package let hasMore: Bool
    package let nextCursor: MeetingSidebarCursor?

    package init(
        items: [MeetingSidebarItem],
        groups: [MeetingDateGroup],
        hasMore: Bool,
        nextCursor: MeetingSidebarCursor? = nil
    ) {
        self.items = items
        self.groups = groups
        self.hasMore = hasMore
        self.nextCursor = nextCursor
    }
}

package enum MeetingSearchCursor: Equatable, Sendable {
    case chronological(MeetingSidebarCursor)
    case relevance(indexRevision: Int, offset: Int)
    case hybrid(ftsRevision: Int, vectorRevision: Int, offset: Int)
}

package struct MeetingSearchPage: Equatable, Sendable {
    package let items: [MeetingSidebarItem]
    package let groups: [MeetingDateGroup]
    package let hasMore: Bool
    package let nextCursor: MeetingSearchCursor?
    package let replacesResults: Bool

    package init(
        items: [MeetingSidebarItem],
        groups: [MeetingDateGroup],
        hasMore: Bool,
        nextCursor: MeetingSearchCursor? = nil,
        replacesResults: Bool
    ) {
        self.items = items
        self.groups = groups
        self.hasMore = hasMore
        self.nextCursor = nextCursor
        self.replacesResults = replacesResults
    }
}
