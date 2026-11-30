#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia

    struct AgentSettingsTests {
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
