import DahliaFoundation
import DahliaStorage
import DahliaUI
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import Foundation
    import GRDB
    import Testing

    struct AgentSettingsTests {
        @Test(arguments: [AgentSettings.ModelUse.intake, .unattended])
        func staleModelPairIsRejectedInsideTheAgentTransaction(use: AgentSettings.ModelUse) async throws {
            let database = try await Task.detached { try AppDatabaseManager(path: ":memory:") }.value
            let agentID = try await database.dbQueue.write { try AgentRecord.insertForTest(in: $0).id }
            let service = ChatSessionEngine(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                historyStore: ChatThreadStore(dbQueue: database.dbQueue)
            )
            try await service.orchestrator.setAgentModel(agentID, use: use, model: "old", effort: "low")
            let expected = try await service.agent(agentID).settings.modelChoice(for: use)
            try await service.orchestrator.changeAgentSettings(agentID) { settings in
                settings.setModelChoice(.init(model: "new", effort: "high"), for: use)
                settings.language = "japanese"
            }
            await #expect(throws: AgentSettingsConflict.self) {
                try await service.orchestrator.setAgentModel(agentID, use: use, model: "old", effort: "max", expected: expected)
            }
            let agent = try await service.agent(agentID)
            #expect(agent.settings.modelChoice(for: use) == .init(model: "new", effort: "high"))
            #expect(agent.settings.language == "japanese")
        }

        @Test func missingKeysUseTheNewAgentDefaults() throws {
            #expect(try JSONDecoder().decode(AgentSettings.self, from: Data("{}".utf8)) == AgentSettings())
            let partial = try JSONDecoder().decode(AgentSettings.self, from: Data(#"{"language":"japanese","smartRouting":false}"#.utf8))
            #expect(partial.language == "japanese" && !partial.smartRouting)
            #expect(partial.workerApprovalMethod == .autoReview && partial.workerDeniedTools.isEmpty)
            #expect(partial.intakeChoice == nil && partial.unattendedChoice == nil)
        }

        @Test func settingsRoundTripAndInvalidValuesFailInsteadOfResettingPermissions() throws {
            let settings = AgentSettings(
                language: "japanese", intakeModel: "intake", intakeEffort: "low", unattendedModel: "notice", unattendedEffort: "high",
                smartRouting: false, workerApprovalMethod: .ask, workerDeniedTools: ["bash"]
            )
            #expect(try JSONDecoder().decode(AgentSettings.self, from: JSONEncoder().encode(settings)) == settings)
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(AgentSettings.self, from: Data(#"{"workerDeniedTools":"bash"}"#.utf8))
            }
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(AgentSettings.self, from: Data(#"{"workerApprovalMethod":"unknown"}"#.utf8))
            }
        }

        @Test(arguments: [#"{"workerApprovalMethod":null}"#, #"{"workerDeniedTools":null}"#])
        func nullPermissionsFailInsteadOfUsingDefaults(json: String) {
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(AgentSettings.self, from: Data(json.utf8))
            }
        }
    }
#endif
