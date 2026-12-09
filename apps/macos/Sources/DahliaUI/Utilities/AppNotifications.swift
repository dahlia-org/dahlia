import Combine
import Foundation

/// SwiftUI's Combine adapter delivers typed process-local events on the UI queue.
@MainActor
package enum AppNotifications {
    package static func publisher<Message: NotificationCenter.AsyncMessage>(_: Message.Type) -> AnyPublisher<Message, Never> {
        NotificationCenter.default.publisher(for: Message.name)
            .compactMap(Message.makeMessage)
            .receive(on: RunLoop.main)
            .eraseToAnyPublisher()
    }
}
