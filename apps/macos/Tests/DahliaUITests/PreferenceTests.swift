import DahliaDomain
import DahliaFoundation
@testable import DahliaUI
#if canImport(Testing)
    import Foundation
    import Testing

    @MainActor
    struct PreferenceTests {
        enum Mode: String { case queue, interrupt }

        @Test
        func preservesRawValuesAndInvalidValueFallback() throws {
            let suite = "PreferenceTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("interrupt", forKey: "mode")
            let preference = Preference(wrappedValue: Mode.queue, PreferenceKey("mode"), store: defaults)
            #expect(preference.wrappedValue == .interrupt)
            preference.projectedValue.wrappedValue = .queue
            #expect(defaults.string(forKey: "mode") == "queue")
            defaults.set("future-mode", forKey: "mode")
            #expect(preference.wrappedValue == .queue)
            #expect(defaults.string(forKey: "mode") == "future-mode")
        }

        @Test
        func honorsRegisteredDefaultsAndRetainsNativeValueTypes() throws {
            let suite = "PreferenceTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.register(defaults: ["enabled": true, "width": 720.0, "count": 12])
            let enabled = Preference(wrappedValue: false, PreferenceKey("enabled"), store: defaults)
            let width = Preference(wrappedValue: 400.0, PreferenceKey("width"), store: defaults)
            let count = Preference(wrappedValue: 0, PreferenceKey("count"), store: defaults)
            #expect(enabled.wrappedValue)
            #expect(width.wrappedValue == 720)
            #expect(count.wrappedValue == 12)
            enabled.wrappedValue = false
            width.wrappedValue = 840.5
            count.wrappedValue = 16
            #expect(!defaults.bool(forKey: "enabled"))
            #expect(defaults.double(forKey: "width") == 840.5)
            #expect(defaults.integer(forKey: "count") == 16)
        }
    }
#endif
