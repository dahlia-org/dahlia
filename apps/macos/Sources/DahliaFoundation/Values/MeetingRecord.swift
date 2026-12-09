import Foundation

/// ミーティングセッションを表す 値。
package struct MeetingRecord: Codable, Equatable, Sendable {
    package var id: UUID
    package var workspaceId: UUID
    package var projectId: UUID?
    package var name: String
    package var description = ""
    package var status: MeetingStatus = .transcriptNotFound
    package var duration: TimeInterval?
    package var createdAt: Date
    package var updatedAt: Date
    package var recordingStartedAt: Date?
    package var calendarEventIcalUid: String?
    package var calendarEventRecurrenceId: String?

    package var effectiveRecordingStartedAt: Date {
        recordingStartedAt ?? createdAt
    }

    package enum CodingKeys: String, CodingKey {
        case id
        case workspaceId = "workspace_id"
        case projectId
        case name
        case description
        case status
        case duration
        case createdAt
        case updatedAt
        case recordingStartedAt
        case calendarEventIcalUid = "calendar_event_ical_uid"
        case calendarEventRecurrenceId = "calendar_event_recurrence_id"
    }

    package init(
        id: UUID,
        workspaceId: UUID,
        projectId: UUID? = nil,
        name: String,
        description: String = "",
        status: MeetingStatus = .transcriptNotFound,
        duration: TimeInterval? = nil,
        createdAt: Date,
        updatedAt: Date,
        recordingStartedAt: Date? = nil,
        calendarEventIcalUid: String? = nil,
        calendarEventRecurrenceId: String? = nil
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.projectId = projectId
        self.name = name
        self.description = description
        self.status = status
        self.duration = duration
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.recordingStartedAt = recordingStartedAt
        self.calendarEventIcalUid = calendarEventIcalUid
        self.calendarEventRecurrenceId = calendarEventRecurrenceId
    }
}
