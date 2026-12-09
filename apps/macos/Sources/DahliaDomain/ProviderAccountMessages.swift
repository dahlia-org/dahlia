import DahliaFoundation
import Foundation

package struct DatabricksConnectionsChanged: EmptyNotificationMessage {
    package typealias Subject = NSObject
    package static let name = Notification.Name("DatabricksConnectionDidChangeNotification")
    package init() {}
}

package struct GoogleAccountsChanged: EmptyNotificationMessage {
    package typealias Subject = NSObject
    package static let name = Notification.Name("GoogleProviderAccountsDidChange")
    package init() {}
}

package struct GoogleCalendarRouteChanged: EmptyNotificationMessage {
    package typealias Subject = NSObject
    package static let name = Notification.Name("GoogleCalendarProviderDidChange")
    package init() {}
}

extension GoogleProviderAccountSessionChange: NotificationCenter.AsyncMessage {
    package typealias Subject = NSObject
    package static let name = Notification.Name("GoogleProviderAccountSessionDidChange")
    package static func makeMessage(_ notification: Notification) -> Self? {
        if let legacy = notification.object as? Self { return legacy }
        guard let accountID = notification.userInfo?["accountID"] as? UUID,
              let disconnected = notification.userInfo?["disconnected"] as? Bool else { return nil }
        return Self(accountID: accountID, disconnected: disconnected)
    }

    package static func makeNotification(_ message: Self) -> Notification { Notification(
        name: name,
        userInfo: ["accountID": message.accountID, "disconnected": message.disconnected]
    ) }
}
