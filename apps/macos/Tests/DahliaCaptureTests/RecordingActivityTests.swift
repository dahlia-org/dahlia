import DahliaFoundation
import Foundation
@testable import DahliaCapture

#if canImport(Testing)
    import Testing

    struct RecordingActivityTests {
        @Test
        func subscriberReceivesCurrentValueAndChanges() async {
            let source = RecordingActivitySource()
            var subscriber = source.updates().makeAsyncIterator()
            #expect(await subscriber.next() == .idle)
            source.update(.active)
            #expect(source.current.isActive)
            #expect(await subscriber.next() == .active)
            source.update(.idle)
            #expect(await subscriber.next() == .idle)
        }

        @Test
        func newSubscriberReplaysActiveStateAndInstancesAreIndependent() async {
            let recording = RecordingActivitySource()
            let idle = RecordingActivitySource()
            recording.update(.active)
            var subscriber = recording.updates().makeAsyncIterator()
            #expect(await subscriber.next() == .active)
            #expect(!idle.current.isActive)
        }

        @Test
        func captureLeaseKeepsActivityUntilAllOwnersFinish() {
            let source = RecordingActivitySource()
            var lease: RecordingActivityLease? = source.beginActivity()
            #expect(lease != nil)
            #expect(source.current.isActive)
            source.update(.active)
            source.update(.idle)
            #expect(source.current.isActive)
            lease = nil
            #expect(!source.current.isActive)
        }

        @Test
        func slowSubscriberKeepsTheCurrentState() async {
            let source = RecordingActivitySource()
            var subscriber = source.updates().makeAsyncIterator()
            for _ in 0 ..< 1000 {
                source.update(.active)
                source.update(.idle)
            }
            source.update(.active)
            #expect(await subscriber.next() == .active)
        }
    }
#endif
