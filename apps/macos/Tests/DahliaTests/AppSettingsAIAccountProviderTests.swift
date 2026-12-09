import DahliaFoundation
@testable import Dahlia
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @Suite(.serialized)
    @MainActor
    struct AppSettingsAIAccountProviderTests {
        private let testSettingsFixture: SettingsCatalogFixture
        private var testSettings: AppSettings { testSettingsFixture.settings }

        init() throws { testSettingsFixture = try SettingsCatalogFixture() }

        @Test
        func providerChangesClearDatabricksProfileButRepeatedSelectionDoesNot() {
            let settings = testSettings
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
