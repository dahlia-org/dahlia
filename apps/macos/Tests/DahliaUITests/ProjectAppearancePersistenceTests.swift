import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaDomain

#if canImport(Testing)
    import Testing

    @MainActor
    struct ProjectAppearancePersistenceTests {
        @Test
        func mcpHierarchyUpdatesPreserveDormantAppearance() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let parent = try store.createProject(name: "Parent", parentProjectID: nil, projectType: .internal).project
            let project = try store.createProject(name: "Styled", parentProjectID: nil, projectType: .personal).project
            let appearance = ProjectAppearance(icon: .music, color: .purple)
            try fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE projects SET icon = ?, color = ? WHERE id = ?",
                    arguments: [appearance.icon.rawValue, appearance.color.rawValue, project.projectID]
                )
            }
            func storedAppearance() throws -> ProjectAppearance? {
                try fixture.manager.dbQueue.read { db in
                    try ProjectRecord.fetchOne(db, key: project.projectID)?.appearance
                }
            }

            let demoted = try store.updateProject(
                id: project.projectID,
                update: ProjectUpdate(parent: .project(parent.projectID), expectedRevision: project.revision)
            ).project
            #expect(try storedAppearance() == appearance)
            let renamed = try store.updateProject(
                id: project.projectID, update: ProjectUpdate(name: "Renamed", expectedRevision: demoted.revision)
            ).project
            #expect(try storedAppearance() == appearance)
            #expect(throws: MeetingAccessError.self) {
                try store.updateProject(
                    id: project.projectID,
                    update: ProjectUpdate(parent: .workspaceRoot, expectedRevision: demoted.revision)
                )
            }
            #expect(try storedAppearance() == appearance)
            let promoted = try store.updateProject(
                id: project.projectID,
                update: ProjectUpdate(parent: .workspaceRoot, expectedRevision: renamed.revision)
            ).project
            #expect(promoted.projectID == project.projectID)
            #expect(!promoted.isTypeInherited)
            #expect(try storedAppearance() == appearance)
        }
    }
#endif
