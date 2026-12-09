import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension MeetingReadStore {
    func summaryDocument(meetingId: UUID) async throws -> SummaryDocument? {
        try await database.read { db in
            try SummaryContent.fetchOne(db, key: meetingId)?.loadDocument()

        }
    }

    func meetingDescription(meetingId: UUID, workspaceId: UUID) async throws -> String? {
        try await database.read { db in
            try SearchQueryService.fetchMeetingDescription(
                id: meetingId,
                workspaceId: workspaceId,
                in: db
            )

        }
    }

    func hoverCard(meetingId: UUID) async throws -> (item: MeetingSidebarItem, description: String, projectAppearance: ProjectAppearance?)? {
        try await database.read { db in
            guard let workspaceId = try MeetingRecord.fetchOne(db, key: meetingId)?.workspaceId,
                  let item = try SearchQueryService.fetchMeetingSidebarItems(
                      ids: [meetingId],
                      workspaceId: workspaceId,
                      in: db
                  ).first else { return nil }
            let description = try SearchQueryService.fetchMeetingDescription(
                id: meetingId,
                workspaceId: workspaceId,
                in: db
            )
            var project = try item.projectId.flatMap { try ProjectRecord.fetchOne(db, key: $0) }
            if let parentID = project?.parentProjectId {
                project = try ProjectRecord.fetchOne(db, key: parentID)
            }
            return (item: item, description: description ?? "", projectAppearance: project?.appearance)

        }
    }

    func containsMeeting(meetingId: UUID, workspaceId: UUID) async throws -> Bool {
        try await database.read { db in
            try MeetingRecord.fetchOne(db, key: meetingId)?.workspaceId == workspaceId

        }
    }

    func hasTranscript(meetingId: UUID) async throws -> Bool {
        try await database.read { db in try TextContentAccess.transcriptCount(meetingId: meetingId, in: db) > 0
        }
    }

    func resolvedProject(projectId: UUID) throws -> ProjectRecord? {
        try database.read { db in
            try ProjectRecord.fetchResolved(id: projectId, in: db)

        }
    }

    func batchPreparation(meetingId: UUID) throws -> (MeetingRecord, [ProjectRecord], WorkspaceRecord?) {
        try database.read { db in
            guard let meeting = try MeetingRecord.fetchOne(db, key: meetingId) else {
                throw SummaryWorkflowPreparationError.meetingUnavailable
            }
            let projects = try ProjectRecord.fetchResolvedAll(workspaceId: meeting.workspaceId, in: db)
            let workspace = try WorkspaceRecord.fetchOne(db, key: meeting.workspaceId)
            return (meeting, projects, workspace)

        }
    }

    func workspaces(meetingIDs: Set<UUID>) async throws -> [WorkspaceRecord] {
        try await database.read { db in
            try meetingIDs.map { meetingID -> WorkspaceRecord in
                guard let meeting = try MeetingRecord.fetchOne(db, key: meetingID),
                      let workspace = try WorkspaceRecord.fetchOne(db, key: meeting.workspaceId) else {
                    throw SummaryWorkflowPreparationError.meetingUnavailable
                }
                return workspace
            }

        }
    }

    func workspace(meetingId: UUID) async throws -> WorkspaceRecord? {
        try await database.read { db in
            try MeetingRecord.fetchOne(db, key: meetingId).flatMap { try WorkspaceRecord.fetchOne(db, key: $0.workspaceId) }

        }
    }

    func resolvedProject(projectId: UUID) async throws -> ProjectRecord? {
        try await database.read { try ProjectRecord.fetchResolved(id: projectId, in: $0) }
    }

    func sidebarItem(id: UUID, workspaceID: UUID) throws -> MeetingSidebarItem? {
        try database.read { db in
            try SearchQueryService.fetchMeetingSidebarItems(ids: [id], workspaceId: workspaceID, in: db).first
        }
    }
}
