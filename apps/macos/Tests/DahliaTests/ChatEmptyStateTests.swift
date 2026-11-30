#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia

    @MainActor
    struct ChatEmptyStateTests {
        @Test
        func newChatCanShowEditableEmptyState() {
            let session = ChatSessionModel(service: TestChatService(mode: .complete), settings: AppSettings())
            #expect(session.canShowEditableEmptyState)
        }

        @Test(arguments: [true, false])
        func editableEmptyStateWaitsForRestoredPermissions(readOnly: Bool) async {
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
            #expect(isLoadWaiting)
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
    }
#endif
