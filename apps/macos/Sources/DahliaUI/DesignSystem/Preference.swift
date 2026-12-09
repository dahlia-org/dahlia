import DahliaDomain
import DahliaFoundation
import Foundation
import SwiftUI

/// SwiftUI bindings use the same preference access and invalidation as services and the settings catalog.
@MainActor
@propertyWrapper
package struct Preference<Value>: DynamicProperty {
    @Environment(PreferencesStore.self) private var environmentPreferences: PreferencesStore?
    private let explicitPreferences: PreferencesStore?
    private let read: @MainActor (PreferencesStore) -> Value
    private let write: @MainActor (PreferencesStore, Value) -> Void

    private var preferences: PreferencesStore {
        guard let preferences = explicitPreferences ?? environmentPreferences else {
            preconditionFailure("Preference requires an injected PreferencesStore")
        }
        return preferences
    }

    package init(wrappedValue fallback: Value, _ key: DahliaFoundation.PreferenceKey<Value>, store: UserDefaults? = nil) {
        explicitPreferences = store.map { PreferencesStore(defaults: $0) }
        read = { $0.value(for: key, default: fallback) }
        write = { $0.set($1, for: key) }
    }

    package init(wrappedValue fallback: Value, _ key: DahliaFoundation.PreferenceKey<Value>, store: UserDefaults? = nil)
        where Value: RawRepresentable,
        Value.RawValue == String {
        explicitPreferences = store.map { PreferencesStore(defaults: $0) }
        read = { $0.value(for: key, default: fallback) }
        write = { $0.set($1, for: key) }
    }

    package var wrappedValue: Value {
        get { read(preferences) }
        nonmutating set { write(preferences, newValue) }
    }

    package var projectedValue: Binding<Value> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}
