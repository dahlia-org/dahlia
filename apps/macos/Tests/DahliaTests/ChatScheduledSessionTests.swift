import DahliaFoundation
import DahliaStorage
#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    extension ChatSessionModelTests {
        @Test
        func readOnlyLiveThreadCanStopWithoutSendingInput() async {
            let service = TestChatService(mode: .block)
            await service.addLiveAttachment(isReadOnly: true)
            let settings = AppSettings()
            settings.currentWorkspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/scheduled-chat-test",
                name: "Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
            let session = ChatSessionController(backendThreadID: "thread-1", service: service, settings: settings)
            await session.restore()
            #expect(await pollUntil { @MainActor in session.isReadOnly && session.turnControl.isGenerating })
            #expect(session.isReadOnly && session.turnControl.isGenerating)
            session.composer.draft = "Must not send"
            session.sendDraft()
            #expect(!session.canSend)
            #expect(await service.sentTextBlocks.isEmpty)
            session.stop()
            #expect(await pollUntil { @MainActor in !session.turnControl.isGenerating })
            #expect(await pollUntil { await service.interruptCount == 1 })
            #expect(await service.interruptCount == 1)
            #expect(!session.turnControl.isGenerating)
            #expect(session.timeline.messages.contains { $0.text == "Saved partial" })
        }

    }
#endif
