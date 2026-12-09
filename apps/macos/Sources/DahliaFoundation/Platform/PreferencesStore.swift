import DahliaFoundation
import Foundation
import Observation

/// Owns preference access without changing existing keys, types, suites, or registration defaults.
@MainActor
@Observable
package final class PreferencesStore {
    @ObservationIgnored package let defaults: UserDefaults
    @ObservationIgnored package let access: PreferencesAccess
    @ObservationIgnored private let notifications: NotificationCenter
    @ObservationIgnored private var observer: NSObjectProtocol?
    private var revision: UInt64 = 0

    package init(defaults: UserDefaults = .standard, notifications: NotificationCenter = .default) {
        self.defaults = defaults
        self.access = PreferencesAccess(defaults: defaults)
        self.notifications = notifications
        observer = notifications.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { [weak self] _ in
            Task { @MainActor [weak self] in self?.invalidate() }
        }
    }

    isolated deinit {
        if let observer { notifications.removeObserver(observer) }
    }

    /// Resolve an optional injection without creating an observation owner.
    package nonisolated static func resolveDefaults(_ defaults: UserDefaults?) -> UserDefaults {
        defaults ?? .standard
    }

    /// Non-UI helpers bootstrap the same saved localization without depending on application UI state.
    package nonisolated static func appLanguage(defaults: UserDefaults = .standard) -> AppLanguage {
        AppLanguage(rawValue: defaults.string(forKey: AppLanguage.userDefaultsKey) ?? "") ?? .system
    }

    package var observationRevision: UInt64 { revision }

    package func read<Value>(_ body: (UserDefaults) -> Value) -> Value {
        _ = revision
        return body(defaults)
    }

    package func value<Value>(for key: String, default fallback: Value) -> Value {
        _ = revision
        // UserDefaults owns the in-memory cache. Do not duplicate it: other settings surfaces still write these keys.
        return defaults.object(forKey: key) as? Value ?? fallback
    }

    package func value<Value: RawRepresentable>(for key: String, default fallback: Value) -> Value where Value.RawValue == String {
        let raw: String = value(for: key, default: fallback.rawValue)
        return Value(rawValue: raw) ?? fallback
    }

    package func set(_ value: some Any, for key: String) {
        invalidate()
        defaults.set(value, forKey: key)
    }

    package func set<Value: RawRepresentable>(_ value: Value, for key: String) where Value.RawValue == String {
        set(value.rawValue, for: key)
    }

    package func remove(for key: String) {
        invalidate()
        defaults.removeObject(forKey: key)
    }

    private func invalidate() {
        ApplicationDiagnostics.performance.emitEvent("PreferencesInvalidated")
        revision &+= 1
    }
}
