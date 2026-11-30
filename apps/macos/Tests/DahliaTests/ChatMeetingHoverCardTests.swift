import Foundation
import GRDB
@testable import Dahlia

#if canImport(Testing)
    import Testing

    @MainActor
    struct ChatMeetingHoverCardTests {
        @Test
        func resolvesReferencedMeetingAfterWorkspaceSwitchAndDeletion() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            let otherWorkspace = WorkspaceRecord(
                id: .v7(), path: nil, name: "Other", createdAt: .now, lastOpenedAt: .now
            )
            let meetingID = UUID.v7()
            try await fixture.manager.dbQueue.write { db in
                try otherWorkspace.insert(db)
                var meeting = MeetingRecord(
                    id: meetingID, workspaceId: fixture.workspace.id, projectId: nil,
                    name: "Planning", createdAt: .now, updatedAt: .now
                )
                meeting.description = "Meeting details"
                try meeting.insert(db)
            }
            let settings = AppSettings()
            settings.currentWorkspace = fixture.workspace
            let viewModel = SidebarViewModel(settings: settings)
            viewModel.setAppDatabase(fixture.manager)
            defer { viewModel.setAppDatabase(nil) }

            let original = try #require(await viewModel.meetingHoverCardContent(id: meetingID))
            #expect(original.item.meetingId == meetingID)
            #expect(original.description == "Meeting details")

            settings.currentWorkspace = otherWorkspace
            let afterSwitch = try #require(await viewModel.meetingHoverCardContent(id: meetingID))
            #expect(afterSwitch.item.workspaceId == fixture.workspace.id)
            #expect(afterSwitch.description == original.description)
            #expect(await viewModel.meetingHoverCardContent(id: .v7()) == nil)

            try await fixture.manager.dbQueue.write { db in
                _ = try MeetingRecord.deleteOne(db, key: meetingID)
            }
            #expect(await viewModel.meetingHoverCardContent(id: meetingID) == nil)
        }
    }
#endif
