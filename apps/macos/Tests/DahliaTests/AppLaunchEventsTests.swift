import DahliaAI
import Foundation
@testable import Dahlia
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct AppLaunchEventsTests {
        @Test
        func launchCallbacksWaitForPreparationAndDrainExactlyOnceInOrder() throws {
            let events = AppLaunchEvents()
            let url = try #require(URL(string: "dahlia://meetings/fixture/canvas"))
            let notification = AppLaunchEvents.Event.notification(action: "open", payload: "fixture")
            var received: [AppLaunchEvents.Event] = []
            events.receive(.url(url))
            events.receive(notification)
            #expect(received.isEmpty)

            events.connect { received.append($0) }
            #expect(received == [.url(url), notification])
            events.receive(notification)
            #expect(received == [.url(url), notification, notification])
            events.connect { received.append($0) }
            #expect(received.count == 3)
        }
    }
#endif
