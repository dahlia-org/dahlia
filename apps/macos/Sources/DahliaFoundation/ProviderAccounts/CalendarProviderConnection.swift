import Foundation

/// The calendar service is independent of the account that authenticates its transport.
/// Microsoft 365 is reserved for a future Databricks adapter; it is not offered in the catalog yet.
package enum CalendarService: String, Sendable {
    case googleCalendar
    case microsoft365
}

package struct CalendarProviderConnection: Identifiable, Equatable, Sendable {
    package init(provider: ProviderAccount, service: CalendarService, displayName: String) {
        self.provider = provider
        self.service = service
        self.displayName = displayName
    }

    package let provider: ProviderAccount
    package let service: CalendarService
    package let displayName: String
    package var id: String { "\(service.rawValue).\(provider.connectionID.uuidString)" }

    package var googleRoute: GoogleCalendarProvider? {
        guard service == .googleCalendar else { return nil }
        switch provider {
        case let .google(id): return .google(accountID: id)
        case let .databricks(id): return .databricks(connectionID: id)
        }
    }
}

package enum CalendarConnectionState: Equatable, Sendable {
    case unconfigured, signedOut, loading, needsCalendarSelection, loaded, failed

    package var requiresUserAttention: Bool {
        switch self {
        case .unconfigured, .signedOut, .needsCalendarSelection, .failed: true
        case .loading, .loaded: false
        }
    }
}
