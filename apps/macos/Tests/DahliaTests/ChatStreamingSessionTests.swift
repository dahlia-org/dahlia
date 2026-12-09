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

            session.draft = "Question"
            session.sendDraft()
            #expect(await waitUntil { session.messages.last?.text == "First second" })

            #expect(session.isGenerating)
            #expect(session.messages.last?.text == "First second")
            session.stop()
            #expect(await waitUntil { !session.isGenerating })
        }

        @Test
        func streamEndingWithoutTerminalEventFinalizesResponse() async {
            let session = makeSession(mode: .finishesWithoutTerminal)

            session.draft = "Question"
            session.sendDraft()
            #expect(await waitUntil { !session.isGenerating })

            #expect(session.messages.last?.text == "Partial answer")
            #expect(session.messages.last?.isStreaming == false)
        }

        @Test
        func terminalEventFinalizesWithoutWaitingForStreamClose() async {
            let session = makeSession(mode: .interruptedThenBlock)

            session.draft = "Question"
            session.sendDraft()
            #expect(await waitUntil { !session.isGenerating })

            #expect(session.messages.last?.text == "Partial answer")
            #expect(session.messages.last?.isStreaming == false)
        }

        @Test
        func bufferedBurstPreservesEveryDelta() async {
            let session = makeSession(mode: .bufferedBurstThenInterrupt)

            session.draft = "Question"
            session.sendDraft()

            #expect(session.isGenerating)
            await session.turnTask?.value
            #expect(!session.isGenerating)
            #expect(session.messages.last?.text == String(repeating: "x", count: 2048))
        }

        private func makeSession(
            mode: TestChatService.Mode,
            updateInterval: Duration = .milliseconds(50)
        ) -> ChatSessionModel {
            let settings = AppSettings()
            settings.currentWorkspace = WorkspaceRecord(
                id: .v7(),
                path: "/tmp/chat-streaming-test-workspace",
                name: "Chat Streaming Test",
                createdAt: .now,
                lastOpenedAt: .now
            )
            return ChatSessionModel(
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
