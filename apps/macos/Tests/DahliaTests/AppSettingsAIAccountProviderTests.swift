@testable import Dahlia

#if canImport(Testing)
    import Testing

    @Suite(.serialized)
    @MainActor
    struct AppSettingsAIAccountProviderTests {
        @Test
        func providerChangesClearDatabricksProfileButRepeatedSelectionDoesNot() {
            let settings = AppSettings.shared
            let originalProvider = settings.aiAccountProviderRawValue
            let originalProfile = settings.aiDatabricksProfile
            defer {
                settings.aiAccountProviderRawValue = originalProvider
                settings.aiDatabricksProfile = originalProfile
            }

            settings.aiAccountProviderRawValue = AIAccountProvider.chatGPTSubscription.rawValue
            settings.aiDatabricksProfile = "DEFAULT"

            settings.aiAccountProvider = .databricks
            #expect(settings.aiDatabricksProfile.isEmpty)

            settings.aiDatabricksProfile = "WORK"
            settings.aiAccountProvider = .chatGPTSubscription
            #expect(settings.aiDatabricksProfile.isEmpty)

            settings.aiDatabricksProfile = "KEEP"
            settings.aiAccountProvider = .chatGPTSubscription
            #expect(settings.aiDatabricksProfile == "KEEP")
        }
    }
#endif
