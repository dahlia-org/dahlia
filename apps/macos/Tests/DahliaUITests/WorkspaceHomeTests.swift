import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct WorkspaceMeetingsFixture {
        let manager: AppDatabaseManager
        let workspaceA = UUID.v7()
        let workspaceB = UUID.v7()
        let meetingA = UUID.v7()
        let meetingA2 = UUID.v7()
        let meetingB = UUID.v7()

        init() throws {
            manager = try AppDatabaseManager(path: ":memory:")
            let now = Date.now
            try manager.dbQueue.write { [self] db in
                for workspace in [workspaceA, workspaceB] {
                    try WorkspaceRecord(id: workspace, path: nil, name: "W", createdAt: now, lastOpenedAt: now).insert(db)
                }
                for (meeting, workspace) in [(meetingA, workspaceA), (meetingA2, workspaceA), (meetingB, workspaceB)] {
                    try MeetingRecord(
                        id: meeting, workspaceId: workspace, projectId: nil, name: "M", status: .ready,
                        duration: nil, createdAt: now, updatedAt: now
                    ).insert(db)
                }
            }
        }
    }

    @MainActor
    struct WorkspaceHomeTests {
        @Test
        func workspacePagesBelongToTheProjectsSectionAndKeepHistory() {
            let navigation = MainWindowNavigation(openMainWindow: {})
            for location in [MainWindowLocation.workspaceHome, .projects] {
                #expect(location.section == .projects && !location.isWorkspaceIndependent)
            }
            navigation.recordNavigation(to: .workspaceHome)
            navigation.recordNavigation(to: .projects)
            #expect(navigation.section == .projects && navigation.currentLocation == .projects && navigation.canGoBack)
        }

        @Test
        func recentMeetingsListTheLatestUpdatedOfTheWorkspace() async throws {
            let fixture = try await Task.detached { try WorkspaceMeetingsFixture() }.value
            try await fixture.manager.dbQueue.write { db in
                for (offset, id) in [fixture.meetingA, fixture.meetingA2].enumerated() {
                    try db.execute(
                        sql: "UPDATE meetings SET name = ?, updatedAt = ? WHERE id = ?",
                        arguments: ["M\(offset)", Date(timeIntervalSinceNow: Double(offset) * 60), id]
                    )
                }
            }
            let model = RecentMeetingsModel()
            model.show(workspaceID: fixture.workspaceA, store: WorkspaceReadStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.items.count == 2 })
            #expect(model.items.map(\.name) == ["M1", "M0"])
        }
    }
#endif
