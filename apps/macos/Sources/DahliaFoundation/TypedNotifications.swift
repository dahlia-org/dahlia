import Foundation

/// A typed NotificationCenter event with no payload. Legacy adapters share its name during migration.
package protocol EmptyNotificationMessage: NotificationCenter.AsyncMessage where Subject == NSObject {
    init()
}

package extension EmptyNotificationMessage {
    static func makeMessage(_: Notification) -> Self? { Self() }
    static func makeNotification(_: Self) -> Notification { Notification(name: name) }
}
