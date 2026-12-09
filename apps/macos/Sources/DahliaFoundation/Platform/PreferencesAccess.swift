import Foundation

/// UserDefaults supports concurrent access; this immutable adapter confines its missing Sendable conformance.
/// Access uses Foundation's cache and preserve externally written values and registration defaults.
package final class PreferencesAccess: @unchecked Sendable {
    private let defaults: UserDefaults

    package init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    package func withDefaults<Value>(_ body: (UserDefaults) throws -> Value) rethrows -> Value {
        try body(defaults)
    }

    package func value<Value>(for key: PreferenceKey<Value>, default fallback: Value) -> Value {
        defaults.object(forKey: key.name) as? Value ?? fallback
    }

    package func optionalValue<Value>(for key: PreferenceKey<Value>) -> Value? {
        defaults.object(forKey: key.name) as? Value
    }

    package func double(for key: PreferenceKey<Double>, default fallback: Double) -> Double {
        defaults.object(forKey: key.name) == nil ? fallback : defaults.double(forKey: key.name)
    }

    package func set<Value>(_ value: Value, for key: PreferenceKey<Value>) {
        defaults.set(value, forKey: key.name)
    }

    package func remove(for key: PreferenceKey<some Any>) {
        defaults.removeObject(forKey: key.name)
    }
}
