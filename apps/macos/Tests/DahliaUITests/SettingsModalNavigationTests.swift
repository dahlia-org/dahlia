#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    @MainActor
    struct SettingsModalNavigationTests {
        @Test
        func destinationsReplaceEditorIdentityAndDismissWithSettings() throws {
            let suite = "SettingsModalNavigationTests-\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let navigation = MainWindowNavigation(settingsDefaults: defaults)
            navigation.openSettings()
            navigation.presentSettingsModal(.piRegistry)
            let first = try #require(navigation.settingsModal)
            guard case .piRegistry = first.destination else {
                Issue.record("The registry destination was not retained")
                return
            }
            navigation.presentSettingsModal(.piRegistry)
            #expect(navigation.settingsModal?.id != first.id)
            navigation.dismissSettingsModal()
            #expect(navigation.settingsModal == nil)
            #expect(navigation.isShowingSettings)
            navigation.presentSettingsModal(.autoReview)
            navigation.dismissSettings()
            #expect(navigation.settingsModal == nil)
            #expect(!navigation.isShowingSettings)
        }
    }
#endif
