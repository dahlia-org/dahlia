import Foundation
@testable import Dahlia

#if canImport(Testing)
    import Testing

    struct ChatConversationItemTests {
        @Test
        func relatedCardsStayWithTheirRequestBeforeNotificationsAndLaterTurns() {
            let question = ChatMessage(id: "question", role: .user, text: "Delegate")
            let reply = ChatMessage(id: "reply", role: .assistant, text: "Started")
            let notice = ChatMessage(id: "notice", role: .notice(.info), text: "Finished")
            let report = ChatMessage(id: "report", role: .assistant, text: "Result")
            let followUp = ChatMessage(id: "follow-up", role: .user, text: "Next task")
            let messages = [question, reply, notice, report, followUp]
            let threads = ["one", "two"].map {
                ChatThreadSummary(id: $0, title: $0, updatedAt: .now, requestMessageID: question.id)
            }
            let anchors = ChatConversationItem.relatedThreadAnchors(threads: threads, messages: messages, currentRunID: nil)
            #expect(ChatConversationItem.build(from: messages, relatedThreadsByMessageID: anchors) == [
                .message(question), .message(reply), .relatedThreads(messageID: reply.id, threads: threads),
                .message(notice), .message(report), .message(followUp),
            ])
            // Viewing another page must not pull an older card to the bottom of that page.
            #expect(ChatConversationItem.build(from: [followUp], relatedThreadsByMessageID: anchors) == [.message(followUp)])
        }

        @Test
        func runningCardsAppearBeforeThinkingWhileMessageIDsAreStillLocal() {
            let runID = UUID.v7()
            let question = ChatMessage(id: "local-question", role: .user, text: "Delegate")
            let pending = ChatMessage(id: "local-reply", role: .assistant, text: "", isStreaming: true)
            let thread = ChatThreadSummary(
                id: "child", title: "Child", updatedAt: .now, requestMessageID: "saved-question", requestRunID: runID
            )
            let anchors = ChatConversationItem.relatedThreadAnchors(threads: [thread], messages: [question, pending], currentRunID: runID)
            #expect(ChatConversationItem.build(
                from: [question, pending], showsStandaloneThinking: true, relatedThreadsByMessageID: anchors
            ) == [.message(question), .relatedThreads(messageID: question.id, threads: [thread]), .thinking])
            #expect(ChatConversationItem.relatedThreadAnchors(
                threads: [thread], messages: [question, pending], currentRunID: .v7()
            ).isEmpty)
        }

        @Test(arguments: [nil, UUID.v7()] as [UUID?])
        func localMessageAnchorsKeepTheRequestingRunAfterNotificationsAndLaterTurns(_ currentRunID: UUID?) {
            let runID = UUID.v7()
            let question = ChatMessage(id: "local-question", role: .user, text: "Delegate", runID: runID)
            let reply = ChatMessage(id: "local-reply", role: .assistant, text: "Started", runID: runID)
            let notice = ChatMessage(role: .notice(.info), text: "A result")
            let next = ChatMessage(role: .user, text: "Next task", runID: .v7())
            let thread = ChatThreadSummary(
                id: "child", title: "Child", updatedAt: .now, requestMessageID: "persisted-question", requestRunID: runID
            )
            let anchors = ChatConversationItem.relatedThreadAnchors(
                threads: [thread], messages: [question, reply, notice, next], currentRunID: currentRunID
            )
            #expect(anchors == [reply.id: [thread]])
        }

        @Test
        func separateRequestsKeepSeparateCards() {
            let messages = [
                ChatMessage(id: "first", role: .user, text: "First task"),
                ChatMessage(id: "first-reply", role: .assistant, text: "Started first"),
                ChatMessage(id: "second", role: .user, text: "Second task"),
                ChatMessage(id: "second-reply", role: .assistant, text: "Started second"),
            ]
            let first = ChatThreadSummary(id: "one", title: "One", updatedAt: .now, requestMessageID: "first")
            let second = ChatThreadSummary(id: "two", title: "Two", updatedAt: .now, requestMessageID: "second")
            let anchors = ChatConversationItem.relatedThreadAnchors(threads: [first, second], messages: messages, currentRunID: nil)
            #expect(anchors == ["first-reply": [first], "second-reply": [second]])
        }

        @Test
        func addsThinkingWhileWaitingForStreamingResponse() {
            let emptyConversation = ChatConversationItem.build(
                from: [],
                showsStandaloneThinking: true
            )
            let previousMessage = ChatMessage(
                id: "previous",
                role: .assistant,
                text: "Previous answer"
            )
            let existingConversation = ChatConversationItem.build(
                from: [previousMessage],
                showsStandaloneThinking: true
            )
            let emptyStreamingResponse = ChatMessage(
                id: "response",
                role: .assistant,
                text: "",
                isStreaming: true
            )
            let streamingConversation = ChatConversationItem.build(
                from: [emptyStreamingResponse],
                showsStandaloneThinking: true
            )

            #expect(emptyConversation == [.thinking])
            #expect(existingConversation == [.message(previousMessage), .thinking])
            #expect(streamingConversation == [.thinking])
        }

        @Test
        func steeredConversationPlacesSingleThinkingIndicatorAfterLatestMessage() {
            let response = ChatMessage(
                id: "response",
                role: .assistant,
                text: "Partial",
                isStreaming: true
            )
            let followUp = ChatMessage(
                id: "follow-up",
                role: .user,
                text: "Additional context"
            )

            let items = ChatConversationItem.build(
                from: [response, followUp],
                showsStandaloneThinking: true
            )

            #expect(items == [.message(response), .message(followUp), .thinking])
        }

        @Test
        func reasoningOnlyLatestResponseShowsThinkingAtTheConversationTail() {
            let response = ChatMessage(
                id: "response",
                role: .assistant,
                text: "",
                reasoning: "Working through it",
                isStreaming: true
            )

            let items = ChatConversationItem.build(
                from: [response],
                showsStandaloneThinking: true
            )

            #expect(items == [.message(response), .thinking])
        }

        @Test(arguments: [false, true])
        func reasoningWithToolsAndRelatedCardsKeepsOneThinkingIndicatorLast(waitingForOutput: Bool) {
            var response = ChatMessage(id: "response", role: .assistant, text: "", reasoning: "Reviewing sources", isStreaming: true)
            response.recordToolActivity(.init(name: "web_search", status: .succeeded, callID: "search"))
            let thread = ChatThreadSummary(id: "task", title: "Research", updatedAt: .now)
            let items = ChatConversationItem.build(
                from: [response], showsStandaloneThinking: waitingForOutput,
                relatedThreadsByMessageID: [response.id: [thread]]
            )
            #expect(items == [.message(response), .relatedThreads(messageID: response.id, threads: [thread]), .thinking])
            #expect(items.count { $0 == .thinking } == 1)
            response.isStreaming = false
            #expect(!ChatConversationItem.build(from: [response]).contains(.thinking))
        }

        @Test
        func steeredReasoningResponseMovesActivityToConversationTail() {
            let response = ChatMessage(
                id: "response",
                role: .assistant,
                text: "",
                reasoning: "Working through it",
                isStreaming: true
            )
            let followUp = ChatMessage(
                id: "follow-up",
                role: .user,
                text: "Additional context"
            )

            let items = ChatConversationItem.build(
                from: [response, followUp],
                showsStandaloneThinking: true
            )

            #expect(items == [.message(response), .message(followUp), .thinking])
            #expect(items.count { $0 == .thinking } == 1)
        }

        @Test
        func completedResponseDoesNotRegainThinkingDuringReconciliation() {
            let message = ChatMessage(
                id: "answer",
                role: .assistant,
                text: "Answer"
            )

            let items = ChatConversationItem.build(
                from: [message],
                showsStandaloneThinking: false
            )

            #expect(items == [.message(message)])
        }

        @Test
        func insertsDividersOnlyAtContextTransitions() throws {
            let meetingA = try ChatContext.meeting(
                id: #require(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")),
                name: "Meeting A",
                calendarEvent: nil
            )
            let meetingB = try ChatContext.meeting(
                id: #require(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")),
                name: "Meeting B",
                calendarEvent: nil
            )
            let messages = [
                ChatMessage(id: "u0", role: .user, text: "No context"),
                ChatMessage(id: "a0", role: .assistant, text: "Answer"),
                ChatMessage(id: "u1", role: .user, text: "A1", context: meetingA),
                ChatMessage(id: "u2", role: .user, text: "A2", context: meetingA),
                ChatMessage(id: "u3", role: .user, text: "B", context: meetingB),
                ChatMessage(id: "u4", role: .user, text: "None"),
            ]

            let dividerIDs = ChatConversationItem.build(from: messages).compactMap { item -> String? in
                guard case let .contextDivider(id, _) = item else { return nil }
                return id
            }

            #expect(dividerIDs == ["u1", "u3", "u4"])
        }

        @Test
        func firstMeetingHasDividerButFirstNoContextDoesNot() throws {
            let context = try ChatContext.meeting(
                id: #require(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")),
                name: "Meeting",
                calendarEvent: nil
            )

            let contextual = ChatConversationItem.build(from: [
                ChatMessage(id: "meeting", role: .user, text: "Question", context: context),
            ])
            let plain = ChatConversationItem.build(from: [
                ChatMessage(id: "plain", role: .user, text: "Question"),
            ])

            #expect(contextual.count == 2)
            #expect(plain.count == 1)
        }

        @Test
        func pagedConversationUsesThePreviousContextForItsFirstMessage() throws {
            let context = try ChatContext.meeting(
                id: #require(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")),
                name: "Meeting",
                calendarEvent: nil
            )
            let message = ChatMessage(id: "continued", role: .user, text: "Continue", context: context)

            let items = ChatConversationItem.build(
                from: [message],
                previousUserContext: context,
                hasPreviousUserMessage: true
            )

            #expect(items == [.message(message)])
        }

        @Test
        func materializingSameCalendarDraftDoesNotStartNewSection() throws {
            let start = Date(timeIntervalSince1970: 1_704_067_200)
            let calendarEvent = ChatCalendarEventContext(
                icalUID: "same-event@example.com",
                title: "Planning",
                description: "",
                start: start,
                end: start.addingTimeInterval(3600)
            )
            let draft = ChatContext.meetingDraft(
                id: UUID.v7(),
                name: "Planning",
                calendarEvent: calendarEvent
            )
            let meeting = try ChatContext.meeting(
                id: #require(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")),
                name: "Planning",
                calendarEvent: calendarEvent
            )
            let items = ChatConversationItem.build(from: [
                ChatMessage(id: "draft", role: .user, text: "Draft question", context: draft),
                ChatMessage(id: "saved", role: .user, text: "Saved question", context: meeting),
            ])
            let dividerCount = items.count { item in
                if case .contextDivider = item { true } else { false }
            }

            #expect(dividerCount == 1)
        }

        @Test
        func restoredDraftWithoutIdentityContinuesWhileMetadataIsUnchanged() {
            let draft = ChatContext.meetingDraft(
                id: nil,
                name: "Unsaved",
                calendarEvent: nil
            )
            let changedDraft = ChatContext.meetingDraft(
                id: nil,
                name: "Renamed",
                calendarEvent: nil
            )
            let items = ChatConversationItem.build(from: [
                ChatMessage(id: "first", role: .user, text: "One", context: draft),
                ChatMessage(id: "second", role: .user, text: "Two", context: draft),
                ChatMessage(id: "third", role: .user, text: "Three", context: changedDraft),
            ])
            let dividerIDs = items.compactMap { item -> String? in
                guard case let .contextDivider(id, _) = item else { return nil }
                return id
            }

            #expect(dividerIDs == ["first", "third"])
        }

        @Test
        func savedMeetingsRemainDistinctEvenWhenTheyShareCalendarMetadata() throws {
            let calendarEvent = ChatCalendarEventContext(
                icalUID: "shared@example.com",
                title: "Event",
                description: "",
                start: Date(timeIntervalSince1970: 1_704_067_200),
                end: Date(timeIntervalSince1970: 1_704_070_800)
            )
            let first = try ChatContext.meeting(
                id: #require(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")),
                name: "First",
                calendarEvent: calendarEvent
            )
            let second = try ChatContext.meeting(
                id: #require(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")),
                name: "Second",
                calendarEvent: calendarEvent
            )
            let items = ChatConversationItem.build(from: [
                ChatMessage(id: "first", role: .user, text: "One", context: first),
                ChatMessage(id: "second", role: .user, text: "Two", context: second),
            ])

            #expect(items.count { if case .contextDivider = $0 { true } else { false } } == 2)
        }

        @Test
        func sameMeetingIDContinuesWhenMetadataChanges() throws {
            let meetingID = try #require(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))
            let first = ChatContext.meeting(
                id: meetingID,
                name: "Original",
                calendarEvent: nil
            )
            let updated = ChatContext.meeting(
                id: meetingID,
                name: "Updated",
                calendarEvent: ChatCalendarEventContext(
                    icalUID: "added@example.com",
                    title: "Added",
                    description: "",
                    start: Date(timeIntervalSince1970: 1_704_067_200),
                    end: Date(timeIntervalSince1970: 1_704_070_800)
                )
            )
            let items = ChatConversationItem.build(from: [
                ChatMessage(id: "first", role: .user, text: "One", context: first),
                ChatMessage(id: "second", role: .user, text: "Two", context: updated),
            ])

            #expect(items.count { if case .contextDivider = $0 { true } else { false } } == 1)
        }

        @Test
        func finishedRunCollapsesStepsAndSteerBeforeTheFinalAnswer() {
            let runID = UUID.v7()
            let start = Date(timeIntervalSince1970: 1000)
            let tool = ChatToolActivity(name: "read", status: .succeeded, callID: "call")
            let question = ChatMessage(id: "question", role: .user, text: "Fix it", runID: runID, timestamp: start)
            let step = ChatMessage(
                id: "step", role: .assistant, text: "Looking", reasoning: "Plan", toolActivities: [tool], runID: runID
            )
            let steer = ChatMessage(id: "steer", role: .user, text: "Also docs", isSteer: true, runID: runID)
            let answer = ChatMessage(
                id: "answer", role: .assistant, text: "Done", reasoning: "Check", runID: runID,
                timestamp: start.addingTimeInterval(36)
            )
            var answerSteps = answer
            answerSteps.text = ""
            var finalAnswer = answer
            finalAnswer.reasoning = ""

            #expect(ChatConversationItem.build(from: [question, step, steer, answer]) == [
                .message(question),
                .work(id: answer.id, messages: [step, steer, answerSteps], duration: 36),
                .message(finalAnswer),
            ])
            // Before history reloads, a live response is one row and its steer follows it.
            #expect(ChatConversationItem.build(from: [question, answer, steer]) == [
                .message(question),
                .work(id: answer.id, messages: [answerSteps, steer], duration: 36),
                .message(finalAnswer),
            ])
        }

        @Test
        func agentChatHeadsSteplessAndStreamingRuns() {
            let runID = UUID.v7()
            let start = Date(timeIntervalSince1970: 1000)
            let question = ChatMessage(id: "question", role: .user, text: "Hi", runID: runID, timestamp: start)
            let answer = ChatMessage(
                id: "answer", role: .assistant, text: "Hello", runID: runID, timestamp: start.addingTimeInterval(13)
            )
            #expect(ChatConversationItem.build(from: [question, answer]) == [.message(question), .message(answer)])
            #expect(ChatConversationItem.build(from: [question, answer], showsRunHeaders: true) == [
                .message(question), .work(id: answer.id, messages: [], duration: 13), .message(answer),
            ])
            var streaming = answer
            streaming.isStreaming = true
            #expect(ChatConversationItem.build(from: [question, streaming]) == [.message(question), .message(streaming)])
            #expect(ChatConversationItem.build(from: [question, streaming], showsRunHeaders: true) == [
                .message(question), .running(id: runID.uuidString, startedAt: start), .message(streaming),
            ])
        }

        @Test
        func agentRunTimingSurvivesInterleavedNotices() {
            let runID = UUID.v7()
            let start = Date(timeIntervalSince1970: 1000)
            let request = ChatMessage(role: .user, text: "Hi", runID: runID, timestamp: start)
            let notification = ChatMessage(role: .notice(.info), text: "Task result", runID: runID, timestamp: start)
            let notice = ChatMessage(role: .notice(.info), text: "Pi notice")
            let laterNotice = ChatMessage(role: .notice(.warning), text: "Another Pi notice")
            let compaction = ChatMessage(role: .compaction(nil), text: "", runID: runID, timestamp: start.addingTimeInterval(5))
            let answer = ChatMessage(role: .assistant, text: "Hello", runID: runID, timestamp: start.addingTimeInterval(13))
            for opener in [request, notification] {
                for interleaved in [[notice], [notice, compaction, laterNotice]] {
                    let prefix = [opener] + interleaved
                    let completed = ChatConversationItem.build(from: prefix + [answer], showsRunHeaders: true)
                    #expect(completed == prefix.map { .message($0) } + [
                        .work(id: answer.id, messages: [], duration: 13), .message(answer),
                    ])
                    var streaming = answer
                    streaming.isStreaming = true
                    let running = ChatConversationItem.build(from: prefix + [streaming], showsRunHeaders: true)
                    #expect(running == prefix.map { .message($0) } + [
                        .running(id: runID.uuidString, startedAt: start), .message(streaming),
                    ])
                }
            }
        }

        @Test
        func agentRunWithoutMatchingOpenerKeepsUnknownDuration() {
            let start = Date(timeIntervalSince1970: 1000)
            let otherRequest = ChatMessage(role: .user, text: "Earlier", runID: .v7(), timestamp: start)
            let answer = ChatMessage(role: .assistant, text: "Hello", runID: .v7(), timestamp: start.addingTimeInterval(13))
            #expect(ChatConversationItem.build(from: [otherRequest, answer], showsRunHeaders: true) == [
                .message(otherRequest), .work(id: answer.id, messages: [], duration: nil), .message(answer),
            ])
        }

        @Test(arguments: [false, true])
        func pagedRunNeverUsesCompactionOrOutputTimeAsItsStart(streaming: Bool) {
            let runID = UUID.v7()
            let start = Date(timeIntervalSince1970: 1000)
            let request = ChatMessage(role: .user, text: "Hi", runID: runID, timestamp: start)
            let notice = ChatMessage(role: .notice(.info), text: "Pi notice")
            let compaction = ChatMessage(
                role: .compaction(.init(tokensBefore: 100, tokensAfter: 50)), text: "", runID: runID,
                timestamp: start.addingTimeInterval(30)
            )
            let laterNotice = ChatMessage(role: .notice(.warning), text: "Another Pi notice")
            let answer = ChatMessage(
                role: .assistant, text: "Hello", isStreaming: streaming, runID: runID, timestamp: start.addingTimeInterval(35)
            )
            let earlier = (0 ..< 39).map { ChatMessage(id: "earlier-\($0)", role: .notice(.info), text: "Earlier") }
            let messages = earlier + [request, notice, compaction, laterNotice, answer]
            let pages = ChatConversationWindow.pageRanges(in: messages)
            let visible = ChatConversationWindow().visibleRange(in: pages)
            #expect(visible.lowerBound == 40)
            let items = ChatConversationItem.build(from: Array(messages[visible]), showsRunHeaders: true)
            let prefix: [ChatConversationItem] = [.message(notice), .message(compaction), .message(laterNotice)]
            #expect(items == prefix + [
                streaming ? .running(id: runID.uuidString, startedAt: nil) : .work(id: answer.id, messages: [], duration: nil),
                .message(answer),
            ])
            let restored = ChatConversationItem.build(from: [request, notice, compaction, laterNotice, answer], showsRunHeaders: true)
            #expect(restored == [.message(request)] + prefix + [
                streaming ? .running(id: runID.uuidString, startedAt: start) : .work(id: answer.id, messages: [], duration: 35),
                .message(answer),
            ])
        }

        @Test(arguments: [false, true])
        func agentRunningHeaderReplacesThinkingWhilePreparationKeepsIt(reasoning: Bool) {
            let runID = UUID.v7()
            let start = Date(timeIntervalSince1970: 1000)
            let request = ChatMessage(role: .user, text: "Hi", runID: runID, timestamp: start)
            let response = ChatMessage(
                role: .assistant, text: "", reasoning: reasoning ? "Checking" : "", isStreaming: true, runID: runID
            )
            let thread = ChatThreadSummary(id: "child", title: "Research", updatedAt: start)
            for waitingForOutput in [false, true] {
                let items = ChatConversationItem.build(
                    from: [request, response], showsStandaloneThinking: waitingForOutput, showsRunHeaders: true,
                    relatedThreadsByMessageID: [request.id: [thread]]
                )
                #expect(items.contains(.running(id: runID.uuidString, startedAt: start)))
                #expect(!items.contains(.thinking))
                #expect(items.contains(.relatedThreads(messageID: request.id, threads: [thread])))
            }
            #expect(ChatConversationItem.build(from: [], showsStandaloneThinking: true, showsRunHeaders: true) == [.thinking])
            #expect(ChatConversationItem.build(from: [request], showsStandaloneThinking: true, showsRunHeaders: true) == [
                .message(request), .thinking,
            ])
        }

        @Test
        func toolEndingRunsRemainExpandedIncludingRestoredToolsAndTrailingSteers() {
            let runID = UUID.v7()
            let question = ChatMessage(role: .user, text: "Fix it", runID: runID)
            var progress = ChatMessage(role: .assistant, text: "Investigating", runID: runID)
            progress.recordToolActivity(.init(name: "read", status: .succeeded))
            let steer = ChatMessage(role: .user, text: "Also docs", isSteer: true, runID: runID)
            #expect(ChatConversationItem.build(from: [question, progress, steer]) == [
                .message(question), .message(progress), .message(steer),
            ])
            let tool = ChatMessage(role: .assistant, text: "", toolActivities: [.init(name: "read", status: .failed)], runID: runID)
            progress.toolActivities = []
            progress.endsWithToolActivity = false
            #expect(ChatConversationItem.build(from: [question, progress, tool]) == [
                .message(question), .message(progress), .message(tool),
            ])
        }

        @Test
        func loadedRunStaysOnOnePageAndMissingOpeningMessageOmitsDuration() throws {
            let runID = UUID.v7()
            let start = Date(timeIntervalSince1970: 1000)
            let question = ChatMessage(role: .user, text: "Fix it", runID: runID, timestamp: start)
            let steps = (0 ..< 60).map { ChatMessage(id: "step-\($0)", role: .assistant, text: "Progress", runID: runID, timestamp: start) }
            let answer = ChatMessage(role: .assistant, text: "Done", runID: runID, timestamp: start.addingTimeInterval(60))
            let next = ChatMessage(role: .user, text: "Next", runID: UUID.v7())
            let messages = [question] + steps + [answer, next]
            #expect(ChatConversationWindow.pageRanges(in: messages) == [0 ..< 62, 62 ..< 63])
            let items = ChatConversationItem.build(from: steps + [answer])
            guard case let .work(_, _, duration) = try #require(items.first) else {
                Issue.record("Expected one work log")
                return
            }
            #expect(duration == nil)
        }

        @Test
        func runningOrUnansweredRunsStayExpanded() {
            let runID = UUID.v7()
            let question = ChatMessage(role: .user, text: "Fix it", runID: runID)
            let tool = ChatToolActivity(name: "read", status: .succeeded)
            let streaming = ChatMessage(
                role: .assistant, text: "Partial", isStreaming: true, toolActivities: [tool], runID: runID
            )
            let stopped = ChatMessage(role: .assistant, text: "", toolActivities: [tool], runID: runID)
            let plain = ChatMessage(role: .assistant, text: "Hello", runID: runID)

            #expect(ChatConversationItem.build(from: [question, streaming]) == [.message(question), .message(streaming)])
            #expect(ChatConversationItem.build(from: [question, stopped]) == [.message(question), .message(stopped)])
            #expect(ChatConversationItem.build(from: [question, plain]) == [.message(question), .message(plain)])
        }
    }
#endif
