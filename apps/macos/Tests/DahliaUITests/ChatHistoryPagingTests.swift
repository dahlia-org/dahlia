import DahliaDomain
import DahliaFoundation
import DahliaStorage
@testable import DahliaUI
#if canImport(Testing)
    import DahliaAI
    import Foundation
    import Testing

    @MainActor
    struct ChatHistoryPagingTests {
        @Test(arguments: [false, true])
        func savedHistorySurvivesDisablingTheLastModel(hasNewerItems: Bool) async {
            let service = TestChatService(mode: .complete, modelErrors: [.requestedModelUnavailable("")])
            let session = session(service: service)
            let coordinator = ChatCoordinator(service: service, settings: TestChatFixtures.appSettings())
            var thread = ChatThreadSummary(id: "thread", title: "History", updatedAt: .now)
            thread.isUnread = true
            thread.lastItemSeq = hasNewerItems ? 2 : 1
            coordinator.history = [thread]
            await coordinator.restoreSession(session)
            #expect(coordinator.history.first?.isUnread == hasNewerItems)
            #expect(!session.timeline.messages.isEmpty)
            #expect(session.composer.models.isEmpty)
            #expect(session.errorMessage == L10n.piEnableModel)
            session.recordFailedSubmission(text: "Retry later")
            coordinator.history = [thread]
            await coordinator.restoreSession(session)
            #expect(session.hasRetryableSubmission)
            #expect(coordinator.history.first?.isUnread == hasNewerItems)
            #expect(!session.composer.models.isEmpty)
            #expect(session.errorMessage == nil)
        }

        @Test(arguments: [false, true])
        func reconciliationAdvancesReadPositionWhileKeepingNoticesOrEarlierHistory(keepsNotice: Bool) async {
            let older = ChatMessage(id: "older", role: .user, text: "Older question")
            let service = TestChatService(
                mode: .blockBeforeOutput,
                earlierPages: ["older": .init(messages: [older], earlierCursor: nil)],
                initialEarlierCursor: "older"
            )
            let session = session(service: service)
            await session.restore()
            #expect(session.timeline.lastLoadedItemSeq == 1)
            if !keepsNotice { await session.loadEarlierMessages() }
            session.composer.draft = "Next question"
            session.sendDraft()
            #expect(await pollUntil { session.turnControl.activeTurnID != nil })
            if keepsNotice { await service.yieldBlockedEvent(.notice(message: "Connected")) }
            await service.yieldBlockedEvent(.completed(itemID: "answer", text: "Final answer"))
            await service.completeBlockedTurn()
            #expect(await pollUntil { !session.hasPendingGenerationWork })
            #expect(session.timeline.lastLoadedItemSeq == 3)
            #expect(session.timeline.messages.last?.text == "Final answer")
            if keepsNotice {
                #expect(session.timeline.messages.contains { $0.role == .notice(.info) })
            } else {
                #expect(session.timeline.messages.first == older)
            }
            session.release()
        }

        @Test(arguments: ["history", "notice", "steer"])
        func completedResponseSeparatesIntermediateTextWhenReconciliationKeepsLiveHistory(retained: String) async throws {
            let older = ChatMessage(id: "older", role: .user, text: "Older question")
            let service = TestChatService(
                mode: .blockBeforeOutput,
                earlierPages: ["older": .init(messages: [older], earlierCursor: nil)],
                initialEarlierCursor: "older"
            )
            let session = session(service: service)
            await session.restore()
            if retained == "history" { await session.loadEarlierMessages() }
            session.composer.draft = "Next question"
            session.sendDraft()
            #expect(await pollUntil { session.turnControl.activeTurnID != nil })
            if retained == "notice" { await service.yieldBlockedEvent(.notice(message: "Connected")) }
            if retained == "steer" {
                session.composer.draft = "Also docs"
                session.sendDraft(mode: .steer)
                #expect(await pollUntil { await service.steeredTextBlocks.count == 1 })
            }
            await service.yieldBlockedEvent(.completed(itemID: "progress", text: "Investigating"))
            await service.yieldBlockedEvent(.toolActivity(.init(name: "read", status: .succeeded)))
            await service.yieldBlockedEvent(.completed(itemID: "answer", text: "Final answer"))
            await service.completeBlockedTurn()
            #expect(await pollUntil { !session.hasPendingGenerationWork })
            let items = ChatConversationItem.build(from: session.timeline.messages)
            let final = try #require(session.timeline.messages.last { $0.role == .assistant })
            #expect(final.text == "Final answer")
            #expect(items.contains { item in
                if case let .work(_, steps, _) = item { return steps.contains { $0.text == "Investigating" } }
                return false
            })
            #expect(!items.contains { item in
                if case let .message(message) = item { return message.text.contains("Investigating") }
                return false
            })
            session.release()
        }

        @Test
        func earlierHistoryIsLoadedOnlyOnRequestAndErrorsKeepTheCursorForRetry() async {
            let older = ChatMessage(id: "older", role: .user, text: "Older question")
            let service = TestChatService(
                mode: .complete,
                earlierPages: ["older": .init(messages: [older], earlierCursor: "oldest")],
                initialEarlierCursor: "older"
            )
            let session = session(service: service)
            await session.restore()
            #expect(session.timeline.messages.count == 2)
            #expect(session.timeline.earlierMessagesCursor == "older")
            #expect(await service.earlierRequests.isEmpty)
            let latest = session.timeline.messages
            await session.loadEarlierMessages()
            #expect(session.timeline.messages == [older] + latest)
            #expect(session.timeline.earlierMessagesCursor == "oldest")
            #expect(!session.timeline.isLoadingEarlierMessages)
            await session.loadEarlierMessages()
            #expect(session.timeline.earlierMessagesError != nil)
            #expect(session.timeline.messages == [older] + latest)
            #expect(session.timeline.earlierMessagesCursor == "oldest")
            #expect(await service.earlierRequests == ["older", "oldest"])
            session.release()
        }

        @Test
        func blockedHistoryCanBeRequestedAgainWithoutChangingTheMessageProjection() async {
            let older = ChatMessage(id: "older", role: .user, text: "Older")
            let service = TestChatService(
                mode: .complete,
                earlierPages: ["older": .init(messages: [older], earlierCursor: nil)],
                initialEarlierCursor: "older"
            )
            let session = session(service: service)
            await session.restore()
            let unchanged = session.timeline.messages
            // The native button observes these availability flags, independently of web row updates.
            session.turnControl.isGenerating = true
            await session.loadEarlierMessages()
            #expect(await service.earlierRequests.isEmpty)
            session.turnControl.isGenerating = false
            #expect(session.timeline.messages == unchanged)
            await session.loadEarlierMessages()
            #expect(await service.earlierRequests == ["older"])
            #expect(session.timeline.messages == [older] + unchanged)
            session.release()
        }

        @Test(arguments: [false, true])
        func obsoleteOrCancelledPagesCannotMutateTheConversation(release: Bool) async {
            let service = TestChatService(
                mode: .complete,
                earlierPages: ["older": .init(
                    messages: [ChatMessage(role: .user, text: "Old")],
                    earlierCursor: nil
                )],
                initialEarlierCursor: "older",
                delaysEarlierMessages: true
            )
            let session = session(service: service)
            await session.restore()
            let latest = session.timeline.messages
            let loading = Task { await session.loadEarlierMessages() }
            #expect(await pollUntil { await service.isEarlierWaiting })
            #expect(session.timeline.isLoadingEarlierMessages)
            // A second click must not launch the same request twice.
            await session.loadEarlierMessages()
            #expect(await service.earlierRequests == ["older"])
            if release { session.release() } else { loading.cancel() }
            await service.completeEarlierLoad()
            await loading.value
            #expect(session.timeline.messages == latest)
            #expect(session.timeline.earlierMessagesCursor == "older")
            #expect(!session.timeline.isLoadingEarlierMessages)
            session.release()
        }

        private func session(service: TestChatService) -> ChatSessionController {
            let settings = AppSettings()
            settings.currentWorkspace = WorkspaceRecord(id: .v7(), path: nil, name: "History", createdAt: .now, lastOpenedAt: .now)
            return ChatSessionController(backendThreadID: "thread", service: service, settings: settings)
        }
    }
#endif
