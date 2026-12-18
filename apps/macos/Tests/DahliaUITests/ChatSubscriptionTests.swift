import DahliaFoundation
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import Foundation
    import Testing

    @MainActor
    struct ChatSubscriptionTests {
        @Test(arguments: [false, true])
        func attachedCompactionKeepsFollowUpsDeliverable(manual: Bool) async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let (events, reader) = AsyncThrowingStream<ChatTurnEvent, any Error>.makeStream()
            await service.setAttachment(ChatTurnHandle(id: .v7(), events: events, defersSteering: manual))
            let session = ChatSessionController(
                backendThreadID: "thread-1", approvalMethod: .autoReview, service: service, settings: TestChatFixtures.appSettings()
            )
            await session.synchronizeThread()
            reader.yield(.started(turnID: "compacting"))
            reader.yield(.compactionStarted)
            #expect(await pollUntil { session.turnControl.isCompacting })
            session.composer.draft = "Follow-up"
            #expect(session.canSend)
            session.sendDraft(mode: .steer)
            if manual {
                #expect(session.turnControl.pendingManualInputs.map(\.text) == ["Follow-up"])
            } else {
                #expect(await pollUntil { await service.steeredTextBlocks == [["Follow-up"]] })
            }
            reader.yield(.compactionEnded(nil))
            reader.yield(.completed(itemID: nil, text: nil))
            reader.finish()
            if manual {
                #expect(await pollUntil { await service.sentTextBlocks == [["Follow-up"]] })
                #expect(await service.steeredTextBlocks.isEmpty)
                await service.completeBlockedTurn()
            }
            #expect(await pollUntil { !session.hasPendingGenerationWork })
        }

        @Test(arguments: [ChatDeliveryMode.steer, .queue])
        func failedGreetingRetriesEachPendingRequestOnce(mode: ChatDeliveryMode) async throws {
            let service = TestChatService(mode: .staleRollout)
            let (events, reader) = AsyncThrowingStream<ChatTurnEvent, any Error>.makeStream()
            await service.setAttachment(ChatTurnHandle(id: .v7(), events: events, defersSteering: true))
            let session = ChatSessionController(
                backendThreadID: "thread-1", approvalMethod: .ask, service: service, settings: TestChatFixtures.appSettings()
            )
            await session.synchronizeThread()
            reader.yield(.started(turnID: "greeting"))
            try #require(await pollUntil { session.turnControl.activeTurnID != nil })
            for message in ["Install", "Verify"] {
                session.composer.draft = message
                session.sendDraft(mode: mode)
            }
            reader.yield(.failed(message: "Connection lost"))
            reader.finish()
            try #require(await pollUntil { !session.turnControl.isGenerating && session.errorMessage != nil })
            #expect(session.hasRetryableSubmission)
            session.retry()
            try #require(await pollUntil { !session.hasPendingGenerationWork })
            #expect(await service.sentTextBlocks == [["Install"], ["Verify"]])
            #expect(await service.steeredTextBlocks.isEmpty)
        }

        @Test(arguments: ["stop", "failure", "eof"])
        func terminatingCompactionRemovesOnlyItsPendingRow(ending: String) async {
            let service = TestChatService(mode: .staleRollout)
            let completed = ChatMessage(role: .compaction(.init(tokensBefore: 900, tokensAfter: 300)), text: "")
            let (events, reader) = AsyncThrowingStream<ChatTurnEvent, any Error>.makeStream()
            await service.setAttachment(ChatTurnHandle(id: .v7(), events: events))
            let session = ChatSessionController(
                backendThreadID: "thread-1", messages: [completed], service: service, settings: AppSettings()
            )
            await session.synchronizeThread()
            reader.yield(.compactionStarted)
            #expect(await pollUntil { session.turnControl.isCompacting })
            if ending == "stop" {
                session.stop()
            } else if ending == "failure" {
                reader.finish(throwing: PiRuntimeError.backendResetForSafety)
            } else {
                reader.finish()
            }
            #expect(await pollUntil { !session.hasPendingGenerationWork })
            #expect(!session.turnControl.isCompacting)
            #expect(!session.timeline.messages.contains { $0.role == .compaction(nil) })
            #expect(session.timeline.messages.contains(completed))
            reader.finish()
        }

        @Test
        func noticePreservingReconciliationKeepsChildCardsAcrossManualRuns() async throws {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = ChatSessionController(
                messages: [ChatMessage(role: .notice(.info), text: "Earlier result")],
                service: service, settings: AppSettings()
            )
            session.composer.draft = "Delegate"
            session.sendDraft()
            #expect(await pollUntil { session.turnControl.activeTurnHandleID != nil })
            let runID = try #require(session.turnControl.activeTurnHandleID)
            await service.yieldBlockedEvent(.delta(itemID: "reply", text: "Started"))
            await service.completeBlockedTurn()
            #expect(await pollUntil { !session.hasPendingGenerationWork })
            let reply = try #require(session.timeline.messages.first { $0.role == .assistant && $0.runID == runID })
            let child = ChatThreadSummary(
                id: "child", title: "Child", updatedAt: .now, requestMessageID: "saved-question", requestRunID: runID
            )
            #expect(ChatConversationItem.relatedThreadAnchors(
                threads: [child], messages: session.timeline.messages, currentRunID: nil
            ) == [reply.id: [child]])
            session.composer.draft = "Next task"
            session.sendDraft()
            #expect(await pollUntil { session.turnControl.activeTurnHandleID != nil && session.turnControl.activeTurnHandleID != runID })
            #expect(ChatConversationItem.relatedThreadAnchors(
                threads: [child], messages: session.timeline.messages, currentRunID: session.turnControl.activeTurnHandleID
            ) == [reply.id: [child]])
            session.stop()
            #expect(await pollUntil { !session.hasPendingGenerationWork })
        }

        @Test
        func cancellingAToolOnlyResponseKeepsItsToolRow() async {
            let service = TestChatService(mode: .blockBeforeOutput)
            let session = ChatSessionController(service: service, settings: AppSettings())
            session.composer.draft = "Inspect"
            session.sendDraft()
            #expect(await pollUntil { session.turnControl.activeTurnHandleID != nil })
            let activity = ChatToolActivity(name: "read", status: .running, callID: "call")
            await service.yieldBlockedEvent(.toolActivity(activity))
            #expect(await pollUntil { session.turnControl.toolActivity == activity })
            session.stop()
            #expect(await pollUntil { !session.hasPendingGenerationWork })
            #expect(session.timeline.messages.flatMap(\.toolActivities) == [activity])
        }

        @Test
        func attachedToolReplayUpdatesTheExistingRowWithinItsRun() async {
            let service = TestChatService(mode: .complete)
            let runID = UUID.v7()
            let previousRunID = UUID.v7()
            let running = ChatToolActivity(name: "read", status: .running, callID: "shared", detail: "README.md")
            let succeeded = ChatToolActivity(name: "read", status: .succeeded, callID: "shared")
            let previous = ChatMessage(id: "previous", role: .assistant, text: "Earlier", toolActivities: [succeeded], runID: previousRunID)
            let restored = ChatMessage(id: "saved-call", role: .assistant, text: "Inspecting", toolActivities: [running], runID: runID)
            let snapshot = ChatThread(id: "thread-1", title: "Thread", messages: [previous, restored], model: nil, reasoningEffort: nil)
            let (events, reader) = AsyncThrowingStream<ChatTurnEvent, any Error>.makeStream()
            await service.setAttachment(ChatTurnHandle(id: runID, events: events, snapshot: snapshot))
            let session = ChatSessionController(backendThreadID: "thread-1", service: service, settings: AppSettings())
            await session.synchronizeThread()
            reader.yield(.toolActivity(running))
            #expect(await pollUntil { session.turnControl.toolActivity == running })
            #expect(session.timeline.messages.flatMap(\.toolActivities).count == 2)
            reader.yield(.toolActivity(succeeded))
            #expect(await pollUntil { session.turnControl.toolActivity == succeeded })
            #expect(session.timeline.messages.first == previous)
            #expect(session.timeline.messages.first { $0.id == "saved-call" }?.toolActivities == [
                .init(name: "read", status: .succeeded, callID: "shared", detail: "README.md"),
            ])
            #expect(session.timeline.messages.flatMap(\.toolActivities).count == 2)
            reader.yield(.completed(itemID: nil, text: nil))
            reader.finish()
            #expect(await pollUntil { !session.turnControl.isGenerating })
        }

        @Test(arguments: [false, true], [false, true])
        func readerOverflowResynchronizesWithoutAResend(attached: Bool, stillRunning: Bool) async {
            let service = TestChatService(mode: .readerOverflow)
            let settings = AppSettings()
            let session = ChatSessionController(backendThreadID: attached ? "thread-1" : nil, service: service, settings: settings)
            if attached {
                await service.setAttachment(ChatTurnHandle(id: .v7(), events: TestChatService.overflowStream()))
            }
            if stillRunning { await service.addLiveAttachment() }
            if attached {
                await session.synchronizeThread()
            } else {
                session.composer.draft = "Question"
                session.sendDraft()
            }
            if stillRunning {
                #expect(await pollUntil { session.turnControl.isGenerating && session.timeline.messages.contains { $0.text == "Saved partial" } })
                await service.completeBlockedTurn()
            }
            #expect(await pollUntil { !session.turnControl.isGenerating && session.timeline.messages.last?.text == "Final answer" })
            #expect(session.errorMessage == nil)
            #expect(session.timeline.messages.filter { $0.role == .assistant }.map(\.text) == ["Final answer"])
            #expect(await service.sentTextBlocks.count == (attached ? 0 : 1))
        }

        @Test
        func aRunThisViewShowedToItsEndIsNotFollowedAgainWhileItWindsDown() async {
            let service = TestChatService(mode: .complete)
            let session = ChatSessionController(backendThreadID: "thread-1", service: service, settings: AppSettings())
            let runID = UUID.v7()
            let (events, reader) = AsyncThrowingStream<ChatTurnEvent, any Error>.makeStream()
            await service.setAttachment(ChatTurnHandle(id: runID, events: events))
            await session.synchronizeThread()
            #expect(session.turnControl.isGenerating)
            // The service still reports the same run, as it does between a stop and the runtime settling.
            for _ in 0 ..< 2 {
                await service.setAttachment(ChatTurnHandle(id: runID, events: AsyncThrowingStream { _ in }))
            }
            reader.finish()
            #expect(await pollUntil { !session.turnControl.isGenerating })
            await session.synchronizeThread()
            #expect(!session.turnControl.isGenerating)
        }

        @Test
        func attachingToARunThisViewDidNotStartKeepsTheModelPickedForTheNextMessage() async {
            let service = TestChatService(mode: .complete)
            let session = ChatSessionController(backendThreadID: "thread-1", service: service, settings: AppSettings())
            session.selectModel("picked-model")
            let (events, reader) = AsyncThrowingStream<ChatTurnEvent, any Error>.makeStream()
            let snapshot = ChatThread(id: "thread-1", title: "Requested", messages: [], model: "agent-model", reasoningEffort: "high")
            await service.setAttachment(ChatTurnHandle(id: .v7(), events: events, snapshot: snapshot))
            await session.synchronizeThread()
            #expect(session.turnControl.isGenerating)
            #expect(session.composer.selectedModelID == "picked-model")
            reader.finish()
            #expect(await pollUntil { !session.turnControl.isGenerating })
            #expect(session.composer.selectedModelID == "picked-model")
        }

    }

#endif
