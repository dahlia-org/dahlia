import Foundation

/// A Google transport route. Calendar pins one per connection; Drive selects its route explicitly.
/// The saved key retains its previous name for the existing Drive selection.
package enum GoogleCalendarProvider: Hashable, Sendable {
    case unassigned
    case google(accountID: UUID)
    case databricks(connectionID: UUID)

    package nonisolated static let userDefaultsKey = "googleCalendarProvider"
    package static let didChange = GoogleCalendarRouteChanged.name

    package var databricksConnectionID: UUID? {
        guard case let .databricks(connectionID) = self else { return nil }
        return connectionID
    }

    package var googleAccountID: UUID? {
        guard case let .google(accountID) = self else { return nil }
        return accountID
    }

    package var storageKey: String {
        switch self {
        case .unassigned: "unassigned"
        case let .google(id): "google-\(id.uuidString)"
        case let .databricks(id): "databricks-\(id.uuidString)"
        }
    }

    package static func current(defaults: PreferencesAccess, directory: ProviderAccountDirectory) -> Self {
        guard let saved = defaults.string(for: PreferenceKey(userDefaultsKey)) else { return .unassigned }
        if saved.hasPrefix("google-"), let id = UUID(uuidString: String(saved.dropFirst(7))),
           directory.googleConnections().contains(where: { $0.id == id }) {
            return .google(accountID: id)
        }
        if let id = UUID(uuidString: saved), directory.databricksConnections().contains(where: { $0.id == id }) {
            return .databricks(connectionID: id)
        }
        return .unassigned
    }

    package static func save(_ provider: Self, defaults: PreferencesAccess) {
        defaults.set(provider.databricksConnectionID?.uuidString ?? provider.storageKey, for: PreferenceKey(userDefaultsKey))
        NotificationCenter.default.post(GoogleCalendarRouteChanged())
    }
}
