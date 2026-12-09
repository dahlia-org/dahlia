import DahliaFoundation
import DahliaStorage
#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    @MainActor
    struct ChatEmptyStateTests {
        @Test
        func newChatCanShowEditableEmptyState() {
            let session = ChatSessionModel(service: TestChatService(mode: .complete), settings: AppSettings())
            #expect(session.canShowEditableEmptyState)
        }

        @Test(arguments: [true, false])
        func editableEmptyStateWaitsForRestoredPermissions(readOnly: Bool) async throws {
            let service = TestChatService(
                mode: .complete,
                delaysLoad: true,
                returnsEmptyHistory: true,
                restoredReadOnly: readOnly
            )
            let settings = AppSettings()
            settings.currentWorkspace = WorkspaceRecord(
                id: .v7(), path: "/tmp/chat-empty-state-test", name: "Test", createdAt: .now, lastOpenedAt: .now
            )
            let session = ChatSessionModel(backendThreadID: "thread-1", service: service, settings: settings)

            #expect(session.needsRestore)
            #expect(!session.canShowEditableEmptyState)
            let restoreTask = Task { await session.restore() }
            let isLoadWaiting = await pollUntil { await service.isLoadWaiting }
            if !isLoadWaiting {
                session.release()
                await service.resumeDelayedLoad()
            }
            try #require(isLoadWaiting)
            #expect(session.isRestoring)
            #expect(!session.canShowEditableEmptyState)

            await service.resumeDelayedLoad()
            await restoreTask.value

            #expect(!session.needsRestore)
            #expect(!session.isRestoring)
            #expect(session.messages.isEmpty)
            #expect(session.isReadOnly == readOnly)
            #expect(session.canShowEditableEmptyState == !readOnly)
        }

        @Test
        func delayedLoadRemembersReleaseBeforeRegistration() async throws {
            let service = TestChatService(mode: .complete, delaysLoad: true)
            await service.resumeDelayedLoad()
            var didFinish = false
            let loadTask = Task {
                defer { didFinish = true }
                _ = try await service.loadThread(id: "thread-1")
            }
            let finished = await pollUntil { didFinish }
            if !finished {
                loadTask.cancel()
                await service.resumeDelayedLoad()
            }
            try #require(finished)
            try await loadTask.value
        }
    }
#endif
