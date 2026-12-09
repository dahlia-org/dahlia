#if canImport(Testing)
    import DahliaDomain
    import DahliaFoundation
    import Foundation
    import Testing

    struct FeaturePreferenceAccessTests {
        @Test func typedAccessSeesReleasedValuesAndExternalChangesInItsOwnSuite() throws {
            let name = "FeaturePreferences.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let access = PreferencesAccess(defaults: defaults)
            let key = PreferenceKey<Int?>("setupTourProgressStep")
            #expect(access.value(for: key, default: nil) == nil)
            defaults.set(7, forKey: key.name)
            #expect(access.value(for: key, default: nil) == 7)
            access.remove(for: key)
            #expect(defaults.object(forKey: key.name) == nil)
            defaults.set("stored-profile", forKey: LocalAccountAISettings.databricksProfileKey)
            #expect(access.localAccountAISettings.databricksProfile == "stored-profile")
            #expect(!access.hasMigratedLocalAccountAISettings)
            access.localAccountAISettings = .init(provider: .chatGPTSubscription, databricksProfile: "updated-profile")
            #expect(defaults.string(forKey: LocalAccountAISettings.databricksProfileKey) == "updated-profile")
            #expect(access.hasMigratedLocalAccountAISettings)
        }

        @Test func typedMCPWriteCannotRestoreARetiredProviderFromAStaleSnapshot() throws {
            let name = "FeaturePreferences.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let access = PreferencesAccess(defaults: defaults)
            let provider = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://retired.example.com")))
            let stale = AgentMCPSettings(providers: [provider], servers: [])
            access.agentMCPSettings = stale
            #expect(access.agentMCPSettings.providers == [provider])
            AgentMCPSettings.retireProviderAccount(provider.id, defaults: PreferencesAccess(defaults: defaults))
            access.agentMCPSettings = stale
            #expect(access.agentMCPSettings.providers.isEmpty)
            #expect(AgentMCPSettings.load(defaults: PreferencesAccess(defaults: defaults)).providers.isEmpty)
        }
    }
#endif
