import DahliaFoundation
import DahliaStorage
import Foundation
@testable import Dahlia
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    @Suite(.timeLimit(.minutes(1)))
    struct ChatStreamingSessionTests {
        @Test
        func trailingUpdateAppearsWhileStreamIsStillWaiting() async {
            let session = makeSession(mode: .burstThenBlock, updateInterval: .milliseconds(10))

            session.composer.draft = "Question"
            session.sendDraft()
            #expect(await waitUntil { session.timeline.messages.last?.text == "First second" })

            #expect(session.turnControl.isGenerating)
            #expect(session.timeline.messages.last?.text == "First second")
            session.stop()
            #expect(await waitUntil { !session.turnControl.isGenerating })
        }

        @Test
        func streamEndingWithoutTerminalEventFinalizesResponse() async {
            let session = makeSession(mode: .finishesWithoutTerminal)

            session.composer.draft = "Question"
            session.sendDraft()
            #expect(await waitUntil { !session.turnControl.isGenerating })

            #expect(session.timeline.messages.last?.text == "Partial answer")
            #expect(session.timeline.messages.last?.isStreaming == false)
        }

        @Test
        func terminalEventFinalizesWithoutWaitingForStreamClose() async {
            let session = makeSession(mode: .interruptedThenBlock)

            session.composer.draft = "Question"
            session.sendDraft()
            #expect(await waitUntil { !session.turnControl.isGenerating })

            #expect(session.timeline.messages.last?.text == "Partial answer")
            #expect(session.timeline.messages.last?.isStreaming == false)
        }

        @Test
        func bufferedBurstPreservesEveryDelta() async {
            let session = makeSession(mode: .bufferedBurstThenInterrupt)

            session.composer.draft = "Question"
            session.sendDraft()

            #expect(session.turnControl.isGenerating)
            await session.turnControl.turnTask?.value
            #expect(!session.turnControl.isGenerating)
            #expect(session.timeline.messages.last?.text == String(repeating: "x", count: 2048))
        }

        private func makeSession(
            mode: TestChatService.Mode,
            updateInterval: Duration = .milliseconds(50)
        ) -> ChatSessionController {
            let settings = AppSettings()
            settings.currentWorkspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/chat-streaming-test-workspace",
                name: "Chat Streaming Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
            return ChatSessionController(
                modelID: "default-model",
                effort: "medium",
                service: TestChatService(mode: mode),
                settings: settings,
                streamingUpdateInterval: updateInterval
            )
        }

        private func waitUntil(
            timeout: Duration = testPollTimeout,
            _ predicate: @MainActor () -> Bool
        ) async -> Bool {
            await pollUntil(timeout: timeout) { predicate() }
        }
    }
#endif
