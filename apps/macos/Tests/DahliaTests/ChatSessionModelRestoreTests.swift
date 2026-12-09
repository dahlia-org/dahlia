import Foundation
@testable import Dahlia
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct ChatSessionModelRestoreTests {
        @Test
        func concurrentRestoreCallsShareOneResumeAndLease() async {
            let service = TestChatService(
                mode: .complete,
                delaysLoad: true,
                restoredApprovalMethod: .ask
            )
            let settings = TestChatFixtures.appSettings()
            let session = ChatSessionModel(
                backendThreadID: "thread-1",
                service: service,
                settings: settings
            )
            let firstRestore = Task { await session.restore() }
            #expect(await pollUntil { await service.isLoadWaiting })

            var secondRestoreStarted = false
            var secondRestoreFinished = false
            let secondRestore = Task {
                secondRestoreStarted = true
                await session.restore()
                secondRestoreFinished = true
            }
            #expect(await pollUntil { secondRestoreStarted })

            #expect(session.isRestoring)
            #expect(!secondRestoreFinished)
            #expect(await service.resumedThreadIDs == ["thread-1"])
            await service.resumeDelayedLoad()
            await firstRestore.value
            await secondRestore.value

            #expect(secondRestoreFinished)
            #expect(!session.needsRestore)
            #expect(!session.messages.isEmpty)
            #expect(await service.acquiredThreadLeaseCount == 1)
        }

        @Test(arguments: [true, false])
        func releaseDuringRestoreRejectsLateHistory(respectsCancellation: Bool) async {
            let service = TestChatService(
                mode: .complete,
                delaysLoad: true,
                respectsLoadCancellation: respectsCancellation
            )
            let session = ChatSessionModel(backendThreadID: "thread-1", service: service, settings: TestChatFixtures.appSettings())
            let loading = Task { await session.restore() }
            #expect(await pollUntil { await service.isLoadWaiting })

            session.release()
            await service.resumeDelayedLoad()
            await loading.value

            #expect(session.isReleased)
            #expect(session.needsRestore)
            #expect(session.messages.isEmpty)
            #expect(!session.isRestoring)
            #expect(session.errorMessage == nil)
            #expect(await service.acquiredThreadLeaseCount == 0)
            await session.restore()
            #expect(await service.resumedThreadIDs == ["thread-1"])
        }

    }
#endif
