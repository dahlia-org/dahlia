import Foundation

/// Registers synchronously and delivers typed notification values on NotificationCenter's main queue.
@MainActor
package final class MainActorNotificationObservation<Value: Sendable> {
    private let center: NotificationCenter
    private let token: NSObjectProtocol

    package init(
        name: Notification.Name,
        center: NotificationCenter = .default,
        decode: @escaping @Sendable (Notification) -> Value?,
        receive: @escaping @MainActor @Sendable (Value) -> Void
    ) {
        self.center = center
        token = center.addObserver(forName: name, object: nil, queue: .main) { notification in
            guard let value = decode(notification) else { return }
            // NotificationCenter guarantees delivery on the main queue, including synchronous MainActor posts.
            // Retain that boundary so sign-out invalidates state and queues cache deletion before returning.
            MainActor.assumeIsolated { receive(value) }
        }
    }

    isolated deinit { center.removeObserver(token) }
}

package extension MainActorNotificationObservation where Value: NotificationCenter.AsyncMessage {
    convenience init(
        message _: Value.Type,
        center: NotificationCenter = .default,
        receive: @escaping @MainActor @Sendable (Value) -> Void
    ) {
        self.init(name: Value.name, center: center, decode: Value.makeMessage, receive: receive)
    }
}
