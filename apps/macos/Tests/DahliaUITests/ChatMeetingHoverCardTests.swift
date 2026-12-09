import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct ChatMeetingHoverCardTests {
        @Test(arguments: [false, true])
        func resolvesReferencedMeetingAfterWorkspaceSwitchAndDeletion(usesSubproject: Bool) async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            let otherWorkspace = WorkspaceRecord(
                id: .v7(), path: nil, name: "Other", createdAt: .now, lastOpenedAt: .now
            )
            let meetingID = UUID.v7()
            let rootID = UUID.v7()
            let childID: UUID? = usesSubproject ? .v7() : nil
            let appearance = ProjectAppearance(icon: .work, color: .purple)
            try await fixture.manager.dbQueue.write { db in
                try otherWorkspace.insert(db)
                try ProjectRecord(
                    id: rootID, workspaceId: fixture.workspace.id, parentProjectId: nil,
                    name: "Root", createdAt: .now, projectType: .undefined, appearance: appearance
                ).insert(db)
                if let childID {
                    try ProjectRecord(
                        id: childID, workspaceId: fixture.workspace.id, parentProjectId: rootID,
                        name: "Child", createdAt: .now, projectType: nil
                    ).insert(db)
                }
                var meeting = MeetingRecord(
                    id: meetingID, workspaceId: fixture.workspace.id, projectId: childID ?? rootID,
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
            #expect(original.projectAppearance == appearance)

            settings.currentWorkspace = otherWorkspace
            let afterSwitch = try #require(await viewModel.meetingHoverCardContent(id: meetingID))
            #expect(afterSwitch.item.workspaceId == fixture.workspace.id)
            #expect(afterSwitch.description == original.description)
            #expect(afterSwitch.projectAppearance == appearance)
            #expect(afterSwitch.item.projectName == (usesSubproject ? "Root/Child" : "Root"))
            #expect(await viewModel.meetingHoverCardContent(id: .v7()) == nil)

            try await fixture.manager.dbQueue.write { db in
                _ = try MeetingRecord.deleteOne(db, key: meetingID)
            }
            #expect(await viewModel.meetingHoverCardContent(id: meetingID) == nil)
        }
    }
#endif
