import DahliaFoundation
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import Foundation
    import Observation
    import Testing

    @MainActor
    struct AccountMeetingSettingsTests {
        @Test
        func clearingTheLocaleKeyNotifiesObserversWithTheDefault() async throws {
            let suiteName = "AccountMeetingSettingsTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            defaults.set("xx_XX", forKey: AppPreferences.liveSubtitleLocaleUserDefaultsKey)
            let preferences = PreferencesStore(defaults: defaults)
            let settings = AppPreferences(preferences: preferences)
            let changes = AsyncStream.makeStream(of: Void.self)
            withObservationTracking {
                #expect(settings.liveSubtitleLocale == "xx_XX")
            } onChange: {
                changes.continuation.yield(())
            }
            preferences.remove(for: PreferenceKeys.liveSubtitleLocale)
            #expect(settings.liveSubtitleLocale == Locale.current.identifier)
            changes.continuation.finish()
            var count = 0
            for await _ in changes.stream {
                count += 1
            }
            #expect(count == 1)
        }
    }
#endif
