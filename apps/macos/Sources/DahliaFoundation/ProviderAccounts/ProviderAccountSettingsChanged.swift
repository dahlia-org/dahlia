import Foundation

package struct ProviderAccountSettingsChanged: Sendable {
    package let accountID: UUID
    package init(accountID: UUID) { self.accountID = accountID }
}
