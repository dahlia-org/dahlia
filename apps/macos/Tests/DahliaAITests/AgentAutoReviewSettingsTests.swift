import DahliaFoundation
import Foundation
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import DahliaAI
    import Testing

    struct AgentAutoReviewSettingsTests {
        @Test
        func reviewerSelectionIsAccountScopedAndCanReturnToChatModel() throws {
            let suite = "AgentAutoReviewSettingsTests.\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            #expect(AgentAutoReviewSettings.model(defaults: PreferencesAccess(defaults: defaults)).isEmpty)
            defaults.set("reviewer/fast", forKey: AgentAutoReviewSettings.defaultsKey())
            #expect(AgentAutoReviewSettings.model(defaults: PreferencesAccess(defaults: defaults)) == "reviewer/fast")
            defaults.set("", forKey: AgentAutoReviewSettings.defaultsKey())
            #expect(AgentAutoReviewSettings.model(defaults: PreferencesAccess(defaults: defaults)).isEmpty)
        }

        @Test
        func triageIsOptInAndAccountScoped() throws {
            let suite = "AgentAutoReviewSettingsTests.\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            #expect(!AgentAutoReviewSettings.triageEnabled(defaults: PreferencesAccess(defaults: defaults)))
            defaults.set(true, forKey: AgentAutoReviewSettings.triageDefaultsKey())
            #expect(AgentAutoReviewSettings.triageEnabled(defaults: PreferencesAccess(defaults: defaults)))
            defaults.set(false, forKey: AgentAutoReviewSettings.triageDefaultsKey())
            #expect(!AgentAutoReviewSettings.triageEnabled(defaults: PreferencesAccess(defaults: defaults)))
        }

        @Test
        func triageRequiresOpenJevWithTheClassifierAPI() throws {
            let gateway = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://example.cloud.databricks.com")))
            func service(_ name: String, api: String) -> JSONValue {
                .object(["name": .string("model-services/\(name)"), "supported_api_types": .array([.string(api)])])
            }
            #expect(AgentAutoReviewSettings.triageConfiguration(services: [], gateway: gateway) == nil)
            #expect(AgentAutoReviewSettings.triageConfiguration(services: [
                service("system.ai.typesafeai-jev", api: "typesafe/v1/systemone"),
                service(AgentAutoReviewSettings.triageModelID, api: "mlflow/v1/responses"),
            ], gateway: gateway) == nil)
            let configuration = try #require(AgentAutoReviewSettings.triageConfiguration(services: [
                service(AgentAutoReviewSettings.triageModelID, api: "typesafe/v1/systemone"),
            ], gateway: gateway)?.objectValue)
            #expect(configuration["model"] == .string(AgentAutoReviewSettings.triageModelID))
            #expect(configuration["provider"] == .string(gateway.id))
            #expect(configuration["endpoint"] == .string("https://example.cloud.databricks.com/ai-gateway/typesafe/v1/systemone"))
            #expect(configuration["apiKey"] == nil)
        }
    }
#endif
