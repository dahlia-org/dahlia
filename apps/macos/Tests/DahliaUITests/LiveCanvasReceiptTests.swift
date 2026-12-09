import DahliaFoundation
@testable import DahliaAI
#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    @MainActor
    struct LiveCanvasReceiptTests {
        private actor Gate {
            private var continuation: CheckedContinuation<Void, Never>?
            var isWaiting: Bool { continuation != nil }
            func wait() async { await withCheckedContinuation { continuation = $0 } }
            func resume() { continuation?.resume()
                continuation = nil
            }
        }

        @Test func earlyAndLateReadersSeeOneReceiptBeforeModelOutput() async throws {
            let preparation = Gate()
            let output = Gate()
            let fixture = try await Task.detached {
                try ChatSessionEngineTests.fixture(prepareTranscriptInputs: { inputs in
                    await preparation.wait()
                    return inputs
                }) { transport in
                    await output.wait()
                    await transport.emit(TestPiTransport.assistantEnd("drawn"))
                    await transport.emit(TestPiTransport.settled())
                }
            }.value
            let thread = try await fixture.chat.startThread(model: nil, effort: "low")
            _ = await fixture.chat.acquireThreadLease(threadID: thread.id)
            let input = LiveCanvasTranscript.message([.init(position: 1, text: "decision")], meetingID: .v7(), stopped: false)
            let run = try await fixture.chat.queueTranscriptRun(threadID: thread.id, input: input)
            try #require(await pollUntil { await preparation.isWaiting })
            let early = ChatSessionController(backendThreadID: thread.id, service: fixture.chat, settings: TestChatFixtures.appSettings())
            defer { early.release() }
            await early.synchronizeThread()
            #expect(early.turnControl.activeTurnHandleID == run)
            let receipt = LiveCanvasTranscript.notice(input)
            #expect(!early.timeline.messages.contains { $0.text == receipt })
            await preparation.resume()
            try #require(await pollUntil { await output.isWaiting })
            #expect(await pollUntil(timeout: .seconds(1)) { early.timeline.messages.filter { $0.text == receipt }.count == 1 })
            let late = ChatSessionController(backendThreadID: thread.id, service: fixture.chat, settings: TestChatFixtures.appSettings())
            defer { late.release() }
            await late.synchronizeThread()
            #expect(late.turnControl.activeTurnHandleID == run)
            #expect(late.timeline.messages.filter { $0.text == receipt }.count == 1)
            await output.resume()
            try #require(await pollUntil { !early.hasPendingGenerationWork && !late.hasPendingGenerationWork })
            for session in [early, late] {
                #expect(session.timeline.messages.filter { $0.text == receipt }.count == 1)
                let noticeIndex = try #require(session.timeline.messages.firstIndex { $0.text == receipt })
                let outputIndex = try #require(session.timeline.messages.firstIndex { $0.role == .assistant && $0.text == "drawn" })
                #expect(noticeIndex < outputIndex)
            }
            await fixture.chat.closeSession(thread.id)
        }
    }
#endif
