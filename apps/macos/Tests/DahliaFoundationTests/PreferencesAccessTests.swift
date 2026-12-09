#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing

    struct PreferencesAccessTests {
        @Test func primitiveReadsPreserveFoundationCoercionAndRegistrationDefaults() throws {
            let suite = "PreferencesAccess.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let access = PreferencesAccess(defaults: defaults)
            #expect(access.optionalValue(for: PreferenceKey<Any>("absent")) == nil)
            #expect(access.value(for: PreferenceKey<Any>("absent"), default: "fallback") as? String == "fallback")
            defaults.register(defaults: ["registered": 17])
            #expect(access.integer(for: PreferenceKey("registered")) == 17)
            for value in ["YES", "0", "42", "3.5"] {
                defaults.set(value, forKey: "value")
                #expect(access.string(for: PreferenceKey("value")) == defaults.string(forKey: "value"))
                #expect(access.bool(for: PreferenceKey("value")) == defaults.bool(forKey: "value"))
                #expect(access.integer(for: PreferenceKey("value")) == defaults.integer(forKey: "value"))
                #expect(access.double(for: PreferenceKey("value")) == defaults.double(forKey: "value"))
            }
            access.set(Data([1, 2]), for: PreferenceKey("data"))
            #expect(defaults.data(forKey: "data") == Data([1, 2]))
            access.remove(for: PreferenceKey<Data>("data"))
            #expect(defaults.object(forKey: "data") == nil)
        }
    }
#endif
