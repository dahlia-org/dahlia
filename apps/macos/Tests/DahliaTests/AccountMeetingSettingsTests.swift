@testable import DahliaDomain
#if canImport(Testing)
    import Combine
    import Foundation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    struct AccountMeetingSettingsTests {
        @Test
        func clearingTheLocaleKeyNotifiesObserversWithTheDefault() throws {
            let suiteName = "AccountMeetingSettingsTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            defaults.set("xx_XX", forKey: AppPreferences.liveSubtitleLocaleUserDefaultsKey)
            var observed: [String] = []
            // The publisher `RecordingStore` follows.
            let subscription = defaults.publisher(for: \.liveSubtitleLocale).sink { observed.append($0) }
            defer { subscription.cancel() }

            defaults.removeObject(forKey: AppPreferences.liveSubtitleLocaleUserDefaultsKey)

            #expect(observed == ["xx_XX", Locale.current.identifier])
        }
    }
#endif
