#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Observation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    @MainActor
    struct MainActorObservationTests {
        @Observable
        final class Model { var value = 0 }

        @Test
        func registersBeforeReturningAndReadsTheCommittedLatestValue() async {
            let model = Model()
            var values: [Int] = []
            let observation = MainActorObservation(read: { model.value }, receive: { values.append($0) })
            #expect(values == [0])
            model.value = 1
            model.value = 2
            #expect(await pollUntil { values.last == 2 })
            #expect(values == [0, 2])
            observation.cancel()
            model.value = 3
            #expect(values == [0, 2])
        }

        @Test
        func scheduledProjectionDoesNotRetainItsSubscription() {
            let model = Model()
            var observation: MainActorObservation<Int>? = MainActorObservation(read: { model.value }, receive: { _ in })
            weak var released = observation
            model.value = 1
            observation = nil
            #expect(released == nil)
        }

        @Test
        func mainActorNotificationInvalidatesStateBeforePostReturns() {
            let center = NotificationCenter()
            let name = Notification.Name("SynchronousTypedNotification")
            var value = 0
            let observation = MainActorNotificationObservation(name: name, center: center, decode: { $0.object as? Int }) {
                value = $0
            }
            center.post(name: name, object: 1)
            #expect(value == 1)
            withExtendedLifetime(observation) {}
        }

        @Test
        func notificationSubscriptionRetainsImmediateBackgroundTransitionsInOrder() async {
            let center = NotificationCenter()
            let name = Notification.Name("ImmediateTypedNotification")
            var values: [Int] = []
            let observation = MainActorNotificationObservation(name: name, center: center, decode: { $0.object as? Int }) {
                values.append($0)
            }
            await Task.detached {
                center.post(name: name, object: 1)
                center.post(name: name, object: 2)
            }.value
            #expect(await pollUntil { values.count == 2 })
            #expect(values == [1, 2])
            withExtendedLifetime(observation) {}
        }
    }
#endif
