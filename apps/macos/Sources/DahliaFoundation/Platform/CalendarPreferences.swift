import Foundation

/// Retains the keys and wire formats used by released clients.
@MainActor
package struct CalendarPreferences {
    private let directory: ProviderAccountDirectory
    private let store: PreferencesStore

    package init(store: PreferencesStore, directory: ProviderAccountDirectory = ProviderAccountDirectory()) {
        self.store = store
        self.directory = directory
    }

    package nonisolated static let originalConnectionKey = "singleAccountMigration.source"

    package nonisolated static func originalDatabricksConnectionID(in defaults: PreferencesAccess) -> UUID? {
        defaults.string(for: PreferenceKey(originalConnectionKey)).flatMap(UUID.init(uuidString:))
    }

    package nonisolated static func enabledSources(in defaults: PreferencesAccess) -> Set<CalendarSource> {
        for key in [CalendarSource.accountEnabledSourcesUserDefaultsKey, CalendarSource.enabledSourcesUserDefaultsKey] {
            if let json = defaults.string(for: PreferenceKey(key)), let sources = decodeSources(json) { return sources }
        }
        if let legacy = defaults.string(for: PreferenceKey("calendarSource")).flatMap(CalendarSource.init(rawValue:)) { return [legacy] }
        return CalendarSource.defaultEnabledSources
    }

    package nonisolated static func decodeSources(_ json: String) -> Set<CalendarSource>? {
        guard !json.isEmpty, let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode([String].self, from: data) else { return nil }
        return Set(raw.compactMap(CalendarSource.init(rawValue:)))
    }

    package nonisolated static func encodeSources(_ sources: Set<CalendarSource>) -> String {
        let raw = CalendarSource.allCases.filter { sources.contains($0) }.map(\.rawValue)
        guard let data = try? JSONEncoder().encode(raw) else { return CalendarSource.defaultEnabledSourcesJSON }
        return String(decoding: data, as: UTF8.self)
    }

    package nonisolated static let googleSelectionKey = "googleCalendarSelectedCalendarIDs"
    package nonisolated static var accountGoogleSelectionKey: String { "\(googleSelectionKey).\(AppAccount.key)" }
    package nonisolated static let macSelectionKey = "macCalendarSelectedCalendarIDs"
    package nonisolated static let macSelectionInitializedKey = "macCalendarDidInitializeSelection"
    package nonisolated static let enabledConnectionsKey = "enabledCalendarProviderConnections"

    package var currentGoogleProvider: GoogleCalendarProvider {
        store.read { GoogleCalendarProvider.current(defaults: $0, directory: directory) }
    }

    package var enabledConnectionIDs: Set<String>? {
        store.read { $0.optionalValue(for: PreferenceKey<[String]>(Self.enabledConnectionsKey)).map(Set.init) }
    }

    package var migratedEnabledConnectionIDs: Set<String> {
        if let saved = enabledConnectionIDs { return saved }
        return store.read { defaults in
            guard Self.enabledSources(in: defaults).contains(.google),
                  let id = Self.originalDatabricksConnectionID(in: defaults) else { return [] }
            return ["googleCalendar.\(id.uuidString)"]
        }
    }

    package func setEnabledConnectionIDs(_ ids: Set<String>) {
        store.set(ids.sorted(), for: Self.enabledConnectionsKey)
    }

    package var macSelectionInitialized: Bool {
        get { store.value(for: Self.macSelectionInitializedKey, default: false) }
        nonmutating set { store.set(newValue, for: Self.macSelectionInitializedKey) }
    }

    package var macSelectedCalendarIDs: Set<String> {
        get { Self.decodeIDs(store.value(for: Self.macSelectionKey, default: "")) }
        nonmutating set { persistIDs(newValue, key: Self.macSelectionKey) }
    }

    package func googleSelectedCalendarIDs(provider: GoogleCalendarProvider, scoped: Bool) -> Set<String> {
        let key = Self.googleSelectionStorageKey(provider: provider, scoped: scoped)
        let legacy: String? = store.read { defaults in
            // Only the original account inherits the pre-connection selection; an explicit empty selection stays empty.
            guard scoped, provider.databricksConnectionID == Self.originalDatabricksConnectionID(in: defaults),
                  provider.databricksConnectionID != nil, defaults.optionalValue(for: PreferenceKey<Any>(key)) == nil else { return nil }
            return defaults.string(for: PreferenceKey(Self.accountGoogleSelectionKey)) ?? defaults.string(for: PreferenceKey(Self.googleSelectionKey))
        }
        if let legacy { store.set(legacy, for: key) }
        return store.read { defaults in
            let json = defaults.string(for: PreferenceKey(key))
                ?? (!scoped && provider.databricksConnectionID != nil ? defaults.string(for: PreferenceKey(Self.googleSelectionKey)) : nil)
            return Self.decodeIDs(json ?? "")
        }
    }

    package func setGoogleSelectedCalendarIDs(_ ids: Set<String>, provider: GoogleCalendarProvider, scoped: Bool) {
        persistIDs(ids, key: Self.googleSelectionStorageKey(provider: provider, scoped: scoped))
    }

    package func removeGoogleSelection(accountID: UUID) {
        store.remove(for: Self.googleSelectionStorageKey(provider: .google(accountID: accountID), scoped: true))
    }

    private nonisolated static func googleSelectionStorageKey(provider: GoogleCalendarProvider, scoped: Bool) -> String {
        switch provider {
        case .unassigned: "\(accountGoogleSelectionKey).unassigned"
        case let .google(id): "\(accountGoogleSelectionKey).google.\(id.uuidString)"
        case let .databricks(id): scoped ? "\(accountGoogleSelectionKey).databricks.\(id.uuidString)" : accountGoogleSelectionKey
        }
    }

    private nonisolated static func decodeIDs(_ json: String) -> Set<String> {
        guard let data = json.data(using: .utf8), let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(ids)
    }

    private func persistIDs(_ ids: Set<String>, key: String) {
        // A String array is always JSON encodable; retain the released JSON String representation.
        guard let data = try? JSONEncoder().encode(ids.sorted()) else { return }
        store.set(String(decoding: data, as: UTF8.self), for: key)
    }

}
