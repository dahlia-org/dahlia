#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Observation
    import Testing
    @testable import DahliaDomain

    @MainActor
    struct CalendarPreferencesTests {
        @Test(arguments: [false, true])
        func originalConnectionInheritsSelectionOnlyWhenAbsent(explicitlyEmpty: Bool) throws {
            let suite = "CalendarPreferences.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let original = UUID.v7()
            let other = UUID.v7()
            let legacy = "[\"primary\"]"
            let scopedKey = "googleCalendarSelectedCalendarIDs.local.databricks.\(original.uuidString)"
            defaults.set(original.uuidString, forKey: CalendarPreferences.originalConnectionKey)
            defaults.set(legacy, forKey: CalendarPreferences.accountGoogleSelectionKey)
            if explicitlyEmpty { defaults.set("[]", forKey: scopedKey) }
            let preferences = CalendarPreferences(store: PreferencesStore(defaults: defaults))

            #expect(preferences.googleSelectedCalendarIDs(provider: .databricks(connectionID: original), scoped: true)
                == (explicitlyEmpty ? [] : ["primary"]))
            #expect(preferences.googleSelectedCalendarIDs(provider: .databricks(connectionID: other), scoped: true).isEmpty)
            #expect(defaults.string(forKey: scopedKey) == (explicitlyEmpty ? "[]" : legacy))
            #expect(defaults.string(forKey: CalendarPreferences.accountGoogleSelectionKey) == legacy)
        }

        @Test
        func selectionsKeepReleasedFormatsAndAreIsolatedByProvider() throws {
            let suite = "CalendarSelectionFormats.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let accountID = UUID.v7()
            let otherID = UUID.v7()
            let preferences = CalendarPreferences(store: PreferencesStore(defaults: defaults))
            preferences.macSelectedCalendarIDs = ["b", "a"]
            preferences.macSelectionInitialized = true
            preferences.setEnabledConnectionIDs(["b", "a"])
            preferences.setGoogleSelectedCalendarIDs(["b", "a"], provider: .google(accountID: accountID), scoped: true)
            preferences.setGoogleSelectedCalendarIDs(["other"], provider: .google(accountID: otherID), scoped: true)

            #expect(defaults.string(forKey: CalendarPreferences.macSelectionKey) == "[\"a\",\"b\"]")
            #expect(defaults.bool(forKey: CalendarPreferences.macSelectionInitializedKey))
            #expect(defaults.stringArray(forKey: CalendarPreferences.enabledConnectionsKey) == ["a", "b"])
            #expect(preferences.macSelectedCalendarIDs == ["a", "b"])
            preferences.removeGoogleSelection(accountID: accountID)
            #expect(preferences.googleSelectedCalendarIDs(provider: .google(accountID: accountID), scoped: true).isEmpty)
            #expect(preferences.googleSelectedCalendarIDs(provider: .google(accountID: otherID), scoped: true) == ["other"])
        }

        @Test
        func removingAPreferenceInvalidatesObservationAndRestoresRegistrationDefault() throws {
            let suite = "CalendarPreferenceRemoval.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.register(defaults: ["enabled": true])
            let store = PreferencesStore(defaults: defaults)
            store.set(false, for: "enabled")
            let revision = store.observationRevision
            store.remove(for: "enabled")
            #expect(store.observationRevision > revision)
            #expect(store.value(for: "enabled", default: false))
        }
    }
#endif
