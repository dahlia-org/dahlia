#if canImport(Testing)
    import Testing
    @testable import DahliaAI

    struct ChatTurnBroadcastTests {
        @Test
        func slowSubscriberIsDisconnectedWithoutFinishingOtherSubscribers() async throws {
            var broadcast = ChatTurnBroadcast()
            let slow = broadcast.subscribe(turnID: "turn") { _ in }
            // The start event and 255 deltas fill the slow reader's buffer.
            for _ in 0 ..< 255 { broadcast.yield(.delta(itemID: "one", text: "a")) }
            #expect(broadcast.readers.count == 1)
            let fast = broadcast.subscribe(turnID: "turn") { _ in }
            let prefix = String(repeating: "a", count: 255)
            broadcast.yield(.delta(itemID: "one", text: "b"))
            #expect(broadcast.readers.count == 1)
            #expect(broadcast.text == prefix + "b")
            broadcast.yield(.completed(itemID: "one", text: prefix + "b"))
            broadcast.finish()

            var fastEvents: [ChatTurnEvent] = []
            for try await event in fast { fastEvents.append(event) }
            #expect(fastEvents == [
                .started(turnID: "turn"), .delta(itemID: "one", text: prefix),
                .delta(itemID: "one", text: "b"), .completed(itemID: "one", text: prefix + "b"),
            ])
            await #expect(throws: ChatTurnBroadcast.ReaderOverflow.self) { for try await _ in slow {} }
        }

        @Test
        func joiningReadersReceiveOnlyCurrentStateBeforeNewEvents() async throws {
            var broadcast = ChatTurnBroadcast()
            let activity = ChatToolActivity(name: "read", status: .running)
            let approval = ChatApprovalRequest(id: "request", kind: .confirmation, reason: "Continue?")
            broadcast.yield(.compactionStarted)
            broadcast.yield(.reasoningDelta(itemID: "one", summaryIndex: 0, text: "thought"))
            broadcast.yield(.delta(itemID: "one", text: "part"))
            broadcast.yield(.toolActivity(activity))
            broadcast.yield(.approvalRequested(approval))
            let first = broadcast.subscribe(turnID: "turn") { _ in }
            broadcast.yield(.approvalResolved(id: approval.id))
            broadcast.yield(.compactionEnded(nil))
            broadcast.completeMessage(itemID: "one", thinking: "", text: "")
            let second = broadcast.subscribe(turnID: "turn") { _ in }
            broadcast.yield(.delta(itemID: "two", text: "next"))
            broadcast.finish()

            var events: [ChatTurnEvent] = []
            for try await event in first { events.append(event) }
            #expect(events == [
                .started(turnID: "turn"), .compactionStarted,
                .reasoningDelta(itemID: "one", summaryIndex: 0, text: "thought"),
                .delta(itemID: "one", text: "part"), .toolActivity(activity), .approvalRequested(approval),
                .approvalResolved(id: approval.id), .compactionEnded(nil), .delta(itemID: "two", text: "next"),
            ])
            events = []
            for try await event in second { events.append(event) }
            #expect(events == [.started(turnID: "turn"), .delta(itemID: "two", text: "next")])
        }
    }
#endif
