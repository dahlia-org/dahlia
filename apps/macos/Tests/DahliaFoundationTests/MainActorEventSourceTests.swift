#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing

    @MainActor
    struct MainActorEventSourceTests {
        @Test func callbacksAreImmediateAndScopedToTheirOwner() {
            let first = MainActorEventSource<Bool>()
            let second = MainActorEventSource<Bool>()
            let received = Events()
            var observation: MainActorEventObservation? = first.observe { received.values.append($0) }
            second.send(true)
            #expect(received.values.isEmpty)
            first.send(true)
            #expect(received.values == [true])
            observation = nil
            first.send(false)
            #expect(received.values == [true])
            #expect(observation == nil)
        }

        @Test func streamsRegisterBeforeConsumptionAndPreserveTransitions() async {
            let source = MainActorEventSource<Bool>()
            let stream = source.events()
            source.send(true)
            source.send(false)
            var iterator = stream.makeAsyncIterator()
            #expect(await iterator.next() == true)
            #expect(await iterator.next() == false)
        }

        @Test func destroyingOwnerFinishesItsStreams() async throws {
            var source: MainActorEventSource<Bool>? = MainActorEventSource()
            let stream = try #require(source?.events())
            source = nil
            var iterator = stream.makeAsyncIterator()
            #expect(await iterator.next() == nil)
        }

        @MainActor private final class Events {
            var values: [Bool] = []
        }
    }
#endif
