import Foundation

/// UserDefaults supports concurrent access; this immutable adapter confines its missing Sendable conformance.
/// Access uses Foundation's cache and preserve externally written values and registration defaults.
package final class PreferencesAccess: @unchecked Sendable {
    private let defaults: UserDefaults

    package init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    package func string(for key: PreferenceKey<String>) -> String? { defaults.string(forKey: key.name) }
    package func bool(for key: PreferenceKey<Bool>) -> Bool { defaults.bool(forKey: key.name) }
    package func integer(for key: PreferenceKey<Int>) -> Int { defaults.integer(forKey: key.name) }
    package func double(for key: PreferenceKey<Double>) -> Double { defaults.double(forKey: key.name) }

    /// Legacy migrations enumerate historical keys; regular consumers read a typed key.
    package var propertyListSnapshot: [String: Any] { defaults.dictionaryRepresentation() }

    package func value<Value>(for key: PreferenceKey<Value>, default fallback: Value) -> Value {
        guard let value = defaults.object(forKey: key.name) else { return fallback }
        return value as? Value ?? fallback
    }

    package func optionalValue<Value>(for key: PreferenceKey<Value>) -> Value? {
        guard let value = defaults.object(forKey: key.name) else { return nil }
        return value as? Value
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
