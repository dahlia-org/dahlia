import DahliaFoundation
#if canImport(Testing)
    import Foundation
    import Observation
    import Testing
    @testable import Dahlia
    @testable import DahliaDomain
    @testable import DahliaUI

    @MainActor
    struct PreferencesStoreTests {
        @Test
        func preservesExistingKeysAndRegistrationDefaults() throws {
            let suite = "PreferencesStore.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.register(defaults: ["registered": true])
            defaults.set("既存値", forKey: "text")
            defaults.set(17, forKey: "count")
            defaults.set(Data([1, 2, 3]), forKey: "bytes")
            let store = PreferencesStore(defaults: defaults)
            #expect(store.value(for: "registered", default: false))
            #expect(store.value(for: "text", default: "") == "既存値")
            #expect(store.value(for: "count", default: 0) == 17)
            #expect(store.value(for: "bytes", default: Data()) == Data([1, 2, 3]))
            store.set(false, for: "registered")
            #expect(defaults.object(forKey: "registered") as? Bool == false)
            defaults.set("updated externally", forKey: "text")
            #expect(store.value(for: "text", default: "") == "updated externally")
        }

        @Test
        func publishesWritesThroughObservation() async throws {
            let suite = "PreferencesObservation.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let store = PreferencesStore(defaults: defaults)
            let (changes, continuation) = AsyncStream<Void>.makeStream()
            withObservationTracking {
                _ = store.value(for: "enabled", default: false)
            } onChange: {
                continuation.yield(())
                continuation.finish()
            }
            store.set(true, for: "enabled")
            var count = 0
            for await _ in changes {
                count += 1
            }
            #expect(count == 1)
            #expect(store.value(for: "enabled", default: false))
        }

        @Test
        func injectedSettingsMigrateAndWriteOnlyTheirOwnSuite() throws {
            let suite = "InjectedSettings.\(UUID())"
            let appearanceSuite = suite + ".appearance"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let appearance = try #require(UserDefaults(suiteName: appearanceSuite))
            defer {
                defaults.removePersistentDomain(forName: suite)
                appearance.removePersistentDomain(forName: appearanceSuite)
            }
            defaults.set("fr-FR", forKey: AppPreferences.transcriptionLocaleUserDefaultsKey)
            defaults.set(true, forKey: "retainAudioAfterBatchTranscription")
            defaults.set(true, forKey: "excludeAllDayCalendarEvents")
            defaults.set("[\"macOS\"]", forKey: CalendarSource.enabledSourcesUserDefaultsKey)
            let settings = AppSettings(appearanceDefaults: appearance, generalDefaults: defaults)
            #expect(settings.transcriptionLocale == "fr-FR")
            #expect(settings.liveSubtitleLocale == "fr-FR")
            #expect(settings.batchAudioRetentionPeriod == .forever)
            #expect(!settings.includesAllDayCalendarEvents)
            #expect(settings.enabledCalendarSources == [.macOS])
            settings.chatDeliveryMode = .steer
            settings.transcriptionLocale = "ja-JP"
            settings.enabledCalendarSources = [.google, .macOS]
            #expect(defaults.string(forKey: AppPreferences.chatDeliveryModeUserDefaultsKey) == "steer")
            #expect(defaults.string(forKey: AppPreferences.transcriptionLocaleUserDefaultsKey) == "ja-JP")
            #expect(AppPreferences.enabledCalendarSources(in: PreferencesAccess(defaults: defaults)) == [.google, .macOS])
            #expect(appearance.object(forKey: AppPreferences.transcriptionLocaleUserDefaultsKey) == nil)
            let restored = AppSettings(appearanceDefaults: appearance, generalDefaults: defaults)
            #expect(restored.chatDeliveryMode == .steer)
            #expect(restored.transcriptionLocale == "ja-JP")
        }
    }
#endif
