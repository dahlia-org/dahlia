#if canImport(Testing)
    import Foundation
    import Synchronization
    import Testing
    @testable import DahliaAI

    struct PiModelsChangedTests {
        @Test
        func typedPostRemainsVisibleToSynchronousNotificationAdapters() {
            let center = NotificationCenter()
            let received = Mutex(0)
            let observer = center.addObserver(forName: PiModelsChanged.name, object: nil, queue: nil) { _ in
                received.withLock { $0 += 1 }
            }
            defer { center.removeObserver(observer) }
            center.post(PiModelsChanged())
            #expect(received.withLock { $0 } == 1)
            #expect(PiModelsChanged.makeMessage(Notification(name: PiModelsChanged.name)) != nil)
        }
    }
#endif
