package enum ChatDeliveryMode: String, CaseIterable, Sendable {
    case steer
    case queue

    package var title: String {
        switch self {
        case .steer: L10n.chatSteer
        case .queue: L10n.chatQueue
        }
    }

    package var symbol: String {
        switch self {
        case .steer: "arrow.up"
        case .queue: "text.badge.plus"
        }
    }

    package func resolved(commandPressed: Bool) -> Self { commandPressed ? opposite : self }

    package var opposite: Self { self == .steer ? .queue : .steer }
}
