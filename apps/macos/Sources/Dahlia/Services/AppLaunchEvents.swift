import DahliaAI
import DahliaUI
import Foundation

/// Native launch callbacks can arrive before database preparation or any feature service exists.
@MainActor
final class AppLaunchEvents {
    enum Event: Equatable {
        case url(URL)
        case notification(action: String, payload: String?)
    }

    private var pending: [Event] = []
    private var handler: ((Event) -> Void)?

    func receive(_ event: Event) {
        if let handler { handler(event) } else { pending.append(event) }
    }

    func connect(_ handler: @escaping (Event) -> Void) {
        self.handler = handler
        let events = pending
        pending.removeAll()
        for event in events {
            handler(event)
        }
    }
}
