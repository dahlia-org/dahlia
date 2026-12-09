import DahliaFoundation
@testable import DahliaUI
#if canImport(Testing)
    import DahliaAI
    import Foundation
    import Testing
    @testable import Dahlia

    @MainActor
    struct ChatConversationWindowTests {
        @Test(arguments: [0, 1, 39, 40, 41, 79, 80, 81, 120, 121])
        func pagesAreAdjacentAndReversingDirectionRestoresTheSameRanges(count: Int) {
            let source = messages(count)
            var window = ChatConversationWindow()
            window.update(in: source)
            var descending = [window.range]
            while window.range.lowerBound > 0 {
                window.earlier(in: source)
                descending.append(window.range)
            }
            #expect(descending.allSatisfy { $0.count <= 40 })
            #expect(descending.reduce(0) { $0 + $1.count } == count)
            for pair in zip(descending, descending.dropFirst()) {
                #expect(pair.1.upperBound == pair.0.lowerBound)
            }
            for expected in descending.reversed().dropFirst() {
                window.later(in: source)
                #expect(window.range == expected)
            }
        }

        @Test
        func historyStaysFrozenAsMessagesArriveAndLatestResumesFollowing() {
            var source = messages(81)
            var window = ChatConversationWindow()
            window.update(in: source)
            window.earlier(in: source)
            #expect(window.range == 1 ..< 41)
            source += (81 ..< 122).map { ChatMessage(id: "m-\($0)", role: .assistant, text: "New") }
            window.update(in: source)
            #expect(window.range == 1 ..< 41)
            window.later(in: source)
            #expect(window.range == 41 ..< 81)
            window.later(in: source)
            #expect(window.range == 81 ..< 121)
            window.later(in: source)
            #expect(window.range == 121 ..< 122)
            #expect(!window.isFollowingLatest)
            window.latest(in: source)
            #expect(window.range == 82 ..< 122 && window.isFollowingLatest)
        }

        @Test
        func laterDoesNotResumeFollowingAtTheLatestBoundary() {
            var source = messages(81)
            var window = ChatConversationWindow()
            window.update(in: source)
            window.earlier(in: source)
            window.later(in: source)
            let revision = window.revision
            #expect(window.range == 41 ..< 81 && !window.isFollowingLatest)
            source.append(ChatMessage(id: "arriving", role: .assistant, text: "New"))
            window.update(in: source)
            #expect(window.range == 41 ..< 81 && window.revision == revision)
            window.latest(in: source)
            #expect(window.range == 42 ..< 82 && window.isFollowingLatest)
        }

        @Test(arguments: [0, 39], ["stay", "later", "later-back"])
        func historyMergePreservesReaderIntentWhenAToolResultDisappears(resultIndex: Int, navigation: String) async {
            let call = ChatMessage(id: "call", role: .assistant, text: "Inspecting", toolActivities: [
                .init(name: "read", status: .running, callID: "read-call"),
            ])
            let result = ChatMessage(id: "result", role: .assistant, text: "", toolActivities: [
                .init(name: "read", status: .succeeded, callID: "read-call"),
            ])
            var seed = messages(78)
            seed[resultIndex] = result
            let service = TestChatService(
                mode: .complete,
                earlierPages: ["seed": .init(messages: seed, earlierCursor: "merge"), "merge": .init(messages: [call], earlierCursor: nil)],
                initialEarlierCursor: "seed", delaysEarlierMessages: true
            )
            let session = ChatSessionController(backendThreadID: "thread", service: service, settings: AppSettings())
            await session.restore()
            let initial = Task { await session.loadEarlierMessages() }
            #expect(await pollUntil { await service.isEarlierWaiting })
            await service.completeEarlierLoad()
            await initial.value
            session.timeline.conversationWindow.latest(in: session.timeline.conversationMessages)
            session.timeline.conversationWindow.earlier(in: session.timeline.conversationMessages)
            #expect(session.timeline.conversationWindow.range == 0 ..< 40)
            let load = Task { await session.loadEarlierMessages() }
            #expect(await pollUntil { await service.isEarlierWaiting })
            if navigation != "stay" { session.timeline.conversationWindow.later(in: session.timeline.conversationMessages) }
            if navigation == "later-back" { session.timeline.conversationWindow.earlier(in: session.timeline.conversationMessages) }
            let selectedIDs = Array(session.timeline.messages[session.timeline.conversationWindow.range]).map(\.id).filter { $0 != "result" }
            let revision = session.timeline.conversationWindow.revision
            await service.completeEarlierLoad()
            await load.value
            #expect(session.timeline.messages.count == 80)
            #expect(session.timeline.messages.first?.id == "call")
            #expect(session.timeline.messages.first?.toolActivities.first?.status == .succeeded)
            #expect(!session.timeline.conversationWindow.isFollowingLatest)
            if navigation == "stay" {
                #expect(Array(session.timeline.messages[session.timeline.conversationWindow.range]).map(\.id) == ["call"])
                session.timeline.conversationWindow.later(in: session.timeline.conversationMessages)
            } else {
                #expect(session.timeline.conversationWindow.revision == revision)
            }
            #expect(Array(session.timeline.messages[session.timeline.conversationWindow.range]).map(\.id) == selectedIDs)
            session.release()
        }

        @Test(arguments: [false, true])
        func longHistoryRevealPreservesSavedLaterPageOrder(folds: Bool) {
            let original = messages(20000)
            var window = ChatConversationWindow()
            window.update(in: original)
            while window.range.lowerBound > 0 {
                window.earlier(in: original)
            }
            let prefix = (0 ..< 40).map { ChatMessage(id: "prefix-\($0)", role: .assistant, text: "Earlier") }
            // The folded case removes a saved Later page's first endpoint, as a tool merge can.
            let removedID = original[40].id
            let updated = prefix + original.filter { !folds || $0.id != removedID }
            let merge = ChatMessage.HistoryMerge(
                messages: updated, earlierCount: prefix.count, replacements: folds ? [removedID: prefix[0].id] : [:]
            )
            window.applyHistory(merge, replacing: original, reveal: true)
            #expect(window.range == 0 ..< 40)
            for page in 0 ..< 3 {
                window.later(in: updated)
                let expected = original[page * 40 ..< (page + 1) * 40].map(\.id).filter { !folds || $0 != removedID }
                #expect(Array(updated[window.range]).map(\.id) == expected)
                #expect(window.range.count <= 40 && !window.isFollowingLatest)
            }
        }

        @Test(arguments: [2, 40, 41], [false, true])
        func fetchedBoundarySurvivesAnEntireFoldedPage(count: Int, callFirst: Bool) async {
            for navigation in ["stay", "later", "later-back", "latest"] {
                let call = ChatMessage(id: "call", role: .assistant, text: "Inspecting", toolActivities: [
                    .init(name: "read", status: .running, callID: "read-call"),
                ])
                let result = ChatMessage(id: "result", role: .assistant, text: "", toolActivities: [
                    .init(name: "read", status: .succeeded, callID: "read-call"),
                ])
                let rows = (0 ..< count - 1).map { ChatMessage(id: "fetched-\($0)", role: .user, text: "Earlier prompt") }
                let fetched = callFirst ? [call] + rows : rows + [call]
                let seed = [result] + messages(38)
                let service = TestChatService(
                    mode: .complete,
                    earlierPages: ["seed": .init(messages: seed, earlierCursor: "merge"), "merge": .init(messages: fetched, earlierCursor: nil)],
                    initialEarlierCursor: "seed", delaysEarlierMessages: true
                )
                let session = ChatSessionController(backendThreadID: "thread", service: service, settings: AppSettings())
                await session.restore()
                let initial = Task { await session.loadEarlierMessages() }
                #expect(await pollUntil { await service.isEarlierWaiting })
                await service.completeEarlierLoad()
                await initial.value
                session.timeline.conversationWindow.latest(in: session.timeline.conversationMessages)
                session.timeline.conversationWindow.earlier(in: session.timeline.conversationMessages)
                #expect(session.timeline.conversationWindow.range == 0 ..< 1)
                let load = Task { await session.loadEarlierMessages() }
                #expect(await pollUntil { await service.isEarlierWaiting })
                if navigation != "stay" { session.timeline.conversationWindow.later(in: session.timeline.conversationMessages) }
                if navigation == "later-back" { session.timeline.conversationWindow.earlier(in: session.timeline.conversationMessages) }
                if navigation == "latest" { session.timeline.conversationWindow.latest(in: session.timeline.conversationMessages) }
                let revision = session.timeline.conversationWindow.revision
                await service.completeEarlierLoad()
                await load.value
                switch navigation {
                case "stay":
                    let revealed = max(0, count - 40) ..< count
                    #expect(session.timeline.conversationWindow.range == revealed)
                    #expect(Array(session.timeline.messages[revealed]).map(\.id) == Array(fetched.suffix(40)).map(\.id))
                    session.timeline.conversationWindow.later(in: session.timeline.conversationMessages)
                    #expect(session.timeline.conversationWindow.range == count ..< count + 40)
                    session.timeline.conversationWindow.earlier(in: session.timeline.conversationMessages)
                    #expect(session.timeline.conversationWindow.range == revealed)
                case "later-back":
                    let callIndex = callFirst ? 0 : count - 1
                    #expect(session.timeline.conversationWindow.range == callIndex ..< callIndex + 1)
                    #expect(session.timeline.conversationWindow.revision == revision)
                case "latest":
                    #expect(session.timeline.conversationWindow.range == count ..< count + 40)
                    #expect(session.timeline.conversationWindow.isFollowingLatest)
                default:
                    #expect(session.timeline.conversationWindow.range == count ..< count + 40)
                    #expect(session.timeline.conversationWindow.revision == revision)
                }
                session.release()
            }
        }

        @Test
        func anEntireFoldedPageKeepsItsReplacementInHistory() {
            let call = ChatMessage(id: "call", role: .assistant, text: "", toolActivities: [
                .init(name: "read", status: .running, callID: "read-call"),
            ])
            let result = ChatMessage(id: "result", role: .assistant, text: "", toolActivities: [
                .init(name: "read", status: .succeeded, callID: "read-call"),
            ])
            let source = [result] + messages(40)
            var window = ChatConversationWindow()
            window.update(in: source)
            window.earlier(in: source)
            let revision = window.revision
            let merge = ChatMessage.mergingEarlierHistory([call], into: source)
            window.applyHistory(merge, replacing: source, reveal: false)
            window.update(in: merge.messages)
            #expect(window.range == 0 ..< 1 && !window.isFollowingLatest)
            #expect(window.revision == revision)
            #expect(merge.messages[window.range.lowerBound].id == "call")
            window.later(in: merge.messages)
            #expect(window.range == 1 ..< 41)
            window.earlier(in: merge.messages)
            #expect(window.range == 0 ..< 1)
        }

        @Test(arguments: [1, 17, 40, 41, 80], ["stay", "later", "later-back"])
        func everySourcePrependPreservesTheSelectedIDsAndScrollIdentity(added: Int, navigation: String) {
            let original = messages(81)
            let updated = (0 ..< added).map { ChatMessage(id: "prefix-\($0)", role: .assistant, text: "Earlier") } + original
            var window = ChatConversationWindow()
            window.update(in: original)
            while window.range.lowerBound > 0 {
                window.earlier(in: original)
            }
            if navigation != "stay" { window.later(in: original) }
            if navigation == "later-back" { window.earlier(in: original) }
            let previous = window.range
            let revision = window.revision
            window.update(in: updated)
            #expect(window.revision == revision)
            #expect(window.range == (previous.lowerBound + added) ..< (previous.upperBound + added))
            #expect(Array(updated[window.range]).map(\.id) == Array(original[previous]).map(\.id))
        }

        @Test
        func repeatedPartialPrependsKeepEveryOlderPageAndItsNeighbors() {
            var source = messages(81)
            var window = ChatConversationWindow()
            window.update(in: source)
            while window.range.lowerBound > 0 {
                window.earlier(in: source)
            }
            for (batch, added) in [17, 5, 41].enumerated() {
                source = (0 ..< added).map { ChatMessage(id: "batch-\(batch)-\($0)", role: .assistant, text: "Earlier") } + source
                window.update(in: source)
                while window.range.lowerBound > 0 {
                    window.earlier(in: source)
                }
            }
            var ascending = [window.range]
            while window.range.upperBound < source.count {
                window.later(in: source)
                ascending.append(window.range)
            }
            #expect(ascending.allSatisfy { $0.count <= 40 })
            #expect(ascending.reduce(0) { $0 + $1.count } == source.count)
            for expected in ascending.reversed().dropFirst() {
                window.earlier(in: source)
                #expect(window.range == expected)
            }
        }

        @Test(arguments: [false, true])
        func tokenAndAppendUpdatesNeverMoveAnOlderSelection(appends: Bool) {
            var source = messages(81)
            var window = ChatConversationWindow()
            window.update(in: source)
            window.earlier(in: source)
            let selected = window.range
            let revision = window.revision
            source[source.count - 1].text += " token"
            if appends { source.append(ChatMessage(id: "new", role: .assistant, text: "New")) }
            window.update(in: source)
            #expect(window.range == selected && window.revision == revision)
        }

        @Test(arguments: [false, true])
        func retryUsesTheSourcePublicationBoundaryAndPreservesNavigation(fails: Bool) async {
            let seed = (0 ..< 79).map { ChatMessage(id: "seed-\($0)", role: .assistant, text: "Seed") }
            let older = (0 ..< 40).map { ChatMessage(id: "older-\($0)", role: .assistant, text: "Older") }
            let service = TestChatService(
                mode: .complete,
                earlierPages: ["seed": .init(messages: seed, earlierCursor: "retry"), "retry": .init(messages: older, earlierCursor: nil)],
                initialEarlierCursor: "seed", delaysEarlierMessages: true
            )
            let session = ChatSessionController(backendThreadID: "thread", service: service, settings: AppSettings())
            await session.restore()
            let initialLoad = Task { await session.loadEarlierMessages() }
            #expect(await pollUntil { await service.isEarlierWaiting })
            await service.completeEarlierLoad()
            await initialLoad.value
            #expect(session.timeline.messages.count == 81)
            // A real failed load exposes the same Retry entry point as the banner.
            await service.failNextEarlierLoad()
            let failure = Task { await session.loadEarlierMessages() }
            #expect(await pollUntil { await service.isEarlierWaiting })
            await service.completeEarlierLoad()
            await failure.value
            #expect(session.timeline.earlierMessagesError != nil)
            while session.timeline.conversationWindow.range.lowerBound > 0 {
                session.timeline.conversationWindow.earlier(in: session.timeline.conversationMessages)
            }
            if fails { await service.failNextEarlierLoad() }
            let retry = Task { await session.loadEarlierMessages() }
            #expect(await pollUntil { await service.isEarlierWaiting })
            session.timeline.conversationWindow.later(in: session.timeline.conversationMessages)
            let selectedIDs = Array(session.timeline.conversationMessages[session.timeline.conversationWindow.range]).map(\.id)
            let revision = session.timeline.conversationWindow.revision
            await service.completeEarlierLoad()
            await retry.value
            #expect(Array(session.timeline.conversationMessages[session.timeline.conversationWindow.range]).map(\.id) == selectedIDs)
            #expect(session.timeline.conversationWindow.revision == revision)
            #expect(session.timeline.messages.count == (fails ? 81 : 121))
            session.release()
        }

        @Test(arguments: [false, true])
        func replacedHistoryRecoversWhenTheSelectedAnchorsNoLongerDefineABoundedPage(expands: Bool) {
            var source = messages(81)
            var window = ChatConversationWindow()
            window.update(in: source)
            window.earlier(in: source)
            let revision = window.revision
            if expands {
                source.insert(contentsOf: (0 ..< 40).map { ChatMessage(id: "replacement-\($0)", role: .assistant, text: "Restored") }, at: 20)
            } else {
                source.remove(at: window.range.lowerBound)
            }
            window.update(in: source)
            #expect(window.isFollowingLatest)
            #expect(window.range == (source.count - 40) ..< source.count)
            #expect(window.revision == revision + 1)
            source[source.count - 1].text += " token"
            window.update(in: source)
            #expect(window.revision == revision + 1)
        }

        @Test(arguments: ["general", "same", "different"])
        func pageContextPreservesTheTransitionFromThePrecedingUser(destination: String) {
            let meeting = ChatContext.meeting(id: .v7(), name: "Meeting", calendarEvent: nil)
            let next: ChatContext? = switch destination {
            case "same": meeting
            case "different": .meeting(id: .v7(), name: "Other", calendarEvent: nil)
            default: nil
            }
            var source = messages(81)
            source[0] = ChatMessage(id: "previous-user", role: .user, text: "Before", context: meeting)
            source[80] = ChatMessage(id: "visible-user", role: .user, text: "After", context: next)
            let boundary = ChatConversationPageContext.resolve(in: source, before: 80, cached: nil)
            #expect(boundary.hasPreviousUser && boundary.context == meeting)
            let items = ChatConversationItem.build(
                from: Array(source[80...]), previousUserContext: boundary.context, hasPreviousUserMessage: boundary.hasPreviousUser
            )
            #expect(items.contains(.contextDivider(id: "visible-user", context: next)) == (destination != "same"))
            // Streaming on the visible page keeps the same cached predecessor metadata.
            source[80].text += " more"
            #expect(ChatConversationPageContext.resolve(in: source, before: 80, cached: boundary).key == boundary.key)
            #expect(!ChatConversationPageContext.resolve(in: source, before: 0, cached: boundary).hasPreviousUser)
        }

        private func messages(_ count: Int) -> [ChatMessage] {
            (0 ..< count).map { ChatMessage(id: "m-\($0)", role: .assistant, text: "Answer \($0)") }
        }
    }
#endif
