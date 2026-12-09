#if canImport(Testing)
    import DahliaDomain
    import DahliaFoundation
    import Foundation
    import Testing

    @MainActor
    struct PreferenceKeyTests {
        @Test func typedReadsAndWritesKeepTheReleasedRepresentationAndSuite() throws {
            let suite = "TypedPreferences.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            // The registration domain is process-wide even for named suites.
            let registered = PreferenceKey<String>(suite + ".registered")
            defaults.register(defaults: [registered.name: "ja-JP"])
            let store = PreferencesStore(defaults: defaults)
            #expect(store.value(for: registered, default: "") == "ja-JP")
            store.set("en-US", for: PreferenceKeys.liveSubtitleLocale)
            #expect(defaults.string(forKey: AppPreferences.liveSubtitleLocaleUserDefaultsKey) == "en-US")
            defaults.set(ChatDeliveryMode.steer.rawValue, forKey: AppPreferences.chatDeliveryModeUserDefaultsKey)
            #expect(store.value(for: PreferenceKeys.chatDeliveryMode, default: ChatDeliveryMode.queue) == ChatDeliveryMode.steer)
            store.set(ChatDeliveryMode.queue, for: PreferenceKeys.chatDeliveryMode)
            #expect(defaults.string(forKey: AppPreferences.chatDeliveryModeUserDefaultsKey) == ChatDeliveryMode.queue.rawValue)
            defaults.set("future-mode", forKey: AppPreferences.chatDeliveryModeUserDefaultsKey)
            #expect(store.value(for: PreferenceKeys.chatDeliveryMode, default: ChatDeliveryMode.queue) == ChatDeliveryMode.queue)
            #expect(defaults.string(forKey: AppPreferences.chatDeliveryModeUserDefaultsKey) == "future-mode")
            store.remove(for: PreferenceKeys.liveSubtitleLocale)
            #expect(defaults.string(forKey: AppPreferences.liveSubtitleLocaleUserDefaultsKey) == nil)
            store.set("en-US", for: registered)
            store.remove(for: registered)
            #expect(store.value(for: registered, default: "") == "ja-JP")
        }
    }
#endif
