import DahliaFoundation
import DahliaStorage
import Foundation
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct InstructionRepositoryTests {
        @Test
        func createUpdateDeleteAndFilterInstructionsByWorkspace() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let repository = database.dbQueue
            let firstWorkspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/test-workspace-1",
                name: "First",
                createdAt: Date(),
                lastOpenedAt: Date()
            )
            let secondWorkspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/test-workspace-2",
                name: "Second",
                createdAt: Date(),
                lastOpenedAt: Date()
            )
            try WorkspaceStore(database: repository).insertWorkspace(firstWorkspace)
            try WorkspaceStore(database: repository).insertWorkspace(secondWorkspace)

            let created = try await InstructionStore(database: repository).createInstruction(
                workspaceId: firstWorkspace.id,
                name: "customer_meeting",
                content: AppPreferences.defaultSummaryPrompt
            )
            _ = try await InstructionStore(database: repository).createInstruction(
                workspaceId: secondWorkspace.id,
                name: "internal_sync",
                content: "# Output Format\n- Internal only"
            )

            #expect(try InstructionStore(database: repository).fetchInstructions(workspaceId: firstWorkspace.id).map(\.id) == [created.id])
            #expect(created.content == AppPreferences.defaultSummaryPrompt)

            try await InstructionStore(database: repository).updateInstruction(
                id: created.id,
                name: "customer_followup",
                content: "# Output Format\n- Updated"
            )

            let fetchedInstruction = try InstructionStore(database: repository).fetchInstruction(id: created.id)
            let updated = try #require(fetchedInstruction)
            #expect(updated.name == "customer_followup")
            #expect(updated.content.contains("Updated"))

            try await InstructionStore(database: repository).deleteInstruction(id: created.id)
            #expect(try InstructionStore(database: repository).fetchInstruction(id: created.id) == nil)
            #expect(try InstructionStore(database: repository).fetchInstructions(workspaceId: firstWorkspace.id).isEmpty)
            #expect(try InstructionStore(database: repository).fetchInstructions(workspaceId: secondWorkspace.id).count == 1)
        }
    }
#endif
