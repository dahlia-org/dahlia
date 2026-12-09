package extension PreferencesStore {
    func value<Value>(for key: PreferenceKey<Value>, default fallback: Value) -> Value {
        value(for: key.name, default: fallback)
    }

    func value<Value: RawRepresentable>(for key: PreferenceKey<Value>, default fallback: Value) -> Value where Value.RawValue == String {
        value(for: key.name, default: fallback)
    }

    func set<Value>(_ value: Value, for key: PreferenceKey<Value>) {
        set(value, for: key.name)
    }

    func set<Value: RawRepresentable>(_ value: Value, for key: PreferenceKey<Value>) where Value.RawValue == String {
        set(value.rawValue, for: key.name)
    }

    func remove(for key: PreferenceKey<some Any>) {
        remove(for: key.name)
    }
}
