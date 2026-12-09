import DahliaFoundation
import Foundation

/// One registered Google identity. Calendar and Drive share this account's credential, not other Google accounts'.
package struct GoogleProviderAccount: Codable, Equatable, Identifiable, Sendable {
    package init(id: UUID, account: GoogleCalendarAccount, name: String? = nil) { self.id = id
        self.account = account
        self.name = name
    }

    package let id: UUID
    package let account: GoogleCalendarAccount
    package var name: String?

    package var displayName: String { name ?? "\(L10n.google) (\(account.email.nilIfBlank ?? account.displayName))" }

    package static let didChange = GoogleAccountsChanged.name
    package static let sessionDidChange = GoogleProviderAccountSessionChange.name
}

package struct GoogleProviderAccountSessionChange: Sendable {
    package init(accountID: UUID, disconnected: Bool) { self.accountID = accountID
        self.disconnected = disconnected
    }

    package let accountID: UUID
    package let disconnected: Bool
}
