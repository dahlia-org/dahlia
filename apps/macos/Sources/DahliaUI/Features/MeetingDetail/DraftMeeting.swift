import DahliaFoundation
import Foundation

package struct DraftMeeting: Equatable {
    package var id: UUID
    package var title: String
    package var linkedCalendarEvent: CalendarEvent?
    package var projectURL: URL?
    package var projectId: UUID?
    package var projectName: String?
    package var allowsCalendarSeriesProjectInheritance = true

    package init(
        id: UUID,
        title: String,
        linkedCalendarEvent: CalendarEvent? = nil,
        projectURL: URL? = nil,
        projectId: UUID? = nil,
        projectName: String? = nil,
        allowsCalendarSeriesProjectInheritance: Bool = true
    ) {
        self.id = id
        self.title = title
        self.linkedCalendarEvent = linkedCalendarEvent
        self.projectURL = projectURL
        self.projectId = projectId
        self.projectName = projectName
        self.allowsCalendarSeriesProjectInheritance = allowsCalendarSeriesProjectInheritance
    }
}

package struct DraftMeetingMaterialization: Equatable {
    package let draftID: UUID
    package let meetingID: UUID

    package init(draftID: UUID, meetingID: UUID) {
        self.draftID = draftID
        self.meetingID = meetingID
    }
}
