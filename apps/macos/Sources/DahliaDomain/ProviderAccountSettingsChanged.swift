import Foundation

/// Account scope is a payload, never a dynamically constructed event name.
package struct ProviderAccountSettingsChanged: NotificationCenter.AsyncMessage {
    package typealias Subject = NSObject
    package static let name = Notification.Name("ProviderAccountSettingsDidChange")
    package let accountID: UUID
    package init(accountID: UUID) { self.accountID = accountID }
    package static func makeMessage(_ notification: Notification) -> Self? {
        guard let accountID = notification.userInfo?["accountID"] as? UUID else { return nil }
        return Self(accountID: accountID)
    }

    package static func makeNotification(_ message: Self) -> Notification { Notification(name: name, userInfo: ["accountID": message.accountID]) }
}
