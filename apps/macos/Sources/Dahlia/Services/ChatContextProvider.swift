import Foundation
import GRDB
import Observation

@MainActor
@Observable
final class ChatContextProvider: ChatContextProviding {
    private(set) var revision = 0
    private var workspaceID: UUID?
    private var meetingID: UUID?
    private var projectID: UUID?
    private var draftMeeting: DraftMeeting?
    private var dbQueue: (any DatabaseWriter)?

    func update(
        workspaceID: UUID?,
        meetingID: UUID?,
        projectID: UUID? = nil,
        draftMeeting: DraftMeeting?,
        dbQueue: (any DatabaseWriter)?
    ) {
        if self.workspaceID != workspaceID || self.meetingID != meetingID || self.projectID != projectID
            || self.draftMeeting?.id != draftMeeting?.id {
            revision += 1
        }
        self.workspaceID = workspaceID
        self.meetingID = meetingID
        self.projectID = projectID
        self.draftMeeting = draftMeeting
        self.dbQueue = dbQueue
    }

    func currentContext(workspaceID: UUID) async throws -> ChatContext? {
        guard self.workspaceID == workspaceID else { return nil }
        if let projectID {
            guard let dbQueue else { throw ChatContextError.selectedProjectUnavailable }
            let project = try await Task.detached(priority: .userInitiated) {
                try dbQueue.read { db in
                    try ProjectRecord.fetchResolved(id: projectID, in: db)
                }
            }.value
            guard let project,
                  project.workspaceId == workspaceID else {
                throw ChatContextError.selectedProjectUnavailable
            }
            return .project(id: project.id, name: project.name, description: project.description)
        }
        if let draftMeeting {
            return .meetingDraft(
                id: draftMeeting.id,
                name: draftMeeting.title,
                calendarEvent: draftMeeting.linkedCalendarEvent.map(Self.calendarContext)
            )
        }

        guard let meetingID else { return nil }
        guard let dbQueue else { throw ChatContextError.selectedMeetingUnavailable }
        return try await Self.meetingContext(for: ChatMeetingTarget(
            workspaceID: workspaceID, meetingID: meetingID, dbQueue: dbQueue
        ))
    }

    static func meetingContext(for target: ChatMeetingTarget) async throws -> ChatContext {
        let repository = MeetingRepository(dbQueue: target.dbQueue)
        let detail = try await repository.fetchChatContext(id: target.meetingID)
        guard let meeting = detail.meeting,
              meeting.workspaceId == target.workspaceID else {
            throw ChatContextError.selectedMeetingUnavailable
        }
        return .meeting(
            id: meeting.id,
            name: meeting.name,
            calendarEvent: detail.calendarEvent.map(Self.calendarContext)
        )
    }

    private static func calendarContext(_ event: CalendarEvent) -> ChatCalendarEventContext {
        ChatCalendarEventContext(
            icalUID: event.icalUid,
            title: event.title,
            description: event.description,
            start: event.startDate,
            end: event.endDate
        )
    }

    private static func calendarContext(_ event: CalendarEventRecord) -> ChatCalendarEventContext {
        ChatCalendarEventContext(
            icalUID: event.icalUid,
            title: event.title,
            description: event.description,
            start: event.start,
            end: event.end
        )
    }
}

enum ChatContextError: LocalizedError, Equatable {
    case selectedMeetingUnavailable
    case selectedProjectUnavailable

    var errorDescription: String? {
        switch self {
        case .selectedMeetingUnavailable:
            L10n.chatSelectedMeetingUnavailable
        case .selectedProjectUnavailable:
            L10n.chatSelectedProjectUnavailable
        }
    }
}
