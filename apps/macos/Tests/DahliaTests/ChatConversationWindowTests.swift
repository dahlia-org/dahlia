#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia

    @MainActor
    struct ChatConversationWindowTests {
        @Test(arguments: [0, 1, 39, 40, 41, 79, 80, 81, 120, 121])
        func pagesAreAdjacentAndReversingDirectionRestoresTheSameRanges(count: Int) {
            var window = ChatConversationWindow()
            var descending = [window.range(messageCount: count)]
            while window.range(messageCount: count).lowerBound > 0 {
                window.earlier(messageCount: count)
                descending.append(window.range(messageCount: count))
            }
            #expect(descending.allSatisfy { $0.count <= 40 })
            #expect(descending.reduce(0) { $0 + $1.count } == count)
            for pair in zip(descending, descending.dropFirst()) {
                #expect(pair.1.upperBound == pair.0.lowerBound)
            }
            for expected in descending.reversed().dropFirst() {
                window.later(messageCount: count)
                #expect(window.range(messageCount: count) == expected)
            }
        }

        @Test
        func appendingAcrossAPageBoundaryDoesNotMoveAnOlderSelection() {
            var window = ChatConversationWindow()
            window.earlier(messageCount: 81)
            #expect(window.range(messageCount: 81) == 40 ..< 80)
            #expect(window.range(messageCount: 122) == 40 ..< 80)
            window.later(messageCount: 122)
            #expect(window.range(messageCount: 122) == 80 ..< 120)
            window.later(messageCount: 122)
            #expect(window.range(messageCount: 122) == 120 ..< 122)
            window.earlier(messageCount: 122)
            #expect(window.range(messageCount: 122) == 80 ..< 120)
        }

        @Test(arguments: [1, 17, 40, 41, 80], ["stay", "later", "later-back"])
        func prependingPreservesExistingPagesUnlessTheRequestingReaderStays(added: Int, navigation: String) {
            let original = messages(81)
            let updated = (0 ..< added).map { ChatMessage(id: "prefix-\($0)", role: .assistant, text: "Earlier") } + original
            var window = ChatConversationWindow()
            window.earliest()
            if navigation != "stay" { window.later(messageCount: original.count) }
            if navigation == "later-back" { window.earlier(messageCount: original.count) }
            let previous = window.range(messageCount: original.count)
            let resetsScroll = window.completeHistoryRequest(
                previousFirstMessageID: original.first?.id, messages: updated, selectionUnchanged: navigation == "stay"
            )
            if navigation == "stay" {
                #expect(resetsScroll)
                #expect(window.range(messageCount: updated.count) == ((added - 1) / 40 * 40) ..< added)
            } else {
                #expect(!resetsScroll)
                #expect(window.range(messageCount: updated.count) == (previous.lowerBound + added) ..< (previous.upperBound + added))
                #expect(Array(updated[window.range(messageCount: updated.count)]).map(\.id) == Array(original[previous]).map(\.id))
            }
        }

        @Test
        func repeatedPartialPrependsKeepEveryOlderPageAndItsNeighbors() {
            var source = messages(81)
            var window = ChatConversationWindow()
            window.earliest()
            for (batch, added) in [17, 5, 41].enumerated() {
                let first = source.first?.id
                source = (0 ..< added).map { ChatMessage(id: "batch-\(batch)-\($0)", role: .assistant, text: "Earlier") } + source
                _ = window.completeHistoryRequest(previousFirstMessageID: first, messages: source, selectionUnchanged: true)
                window.earliest()
            }
            var ascending = [window.range(messageCount: source.count)]
            while window.range(messageCount: source.count).upperBound < source.count {
                window.later(messageCount: source.count)
                ascending.append(window.range(messageCount: source.count))
            }
            #expect(ascending.allSatisfy { $0.count <= 40 })
            #expect(ascending.reduce(0) { $0 + $1.count } == source.count)
            for expected in ascending.reversed().dropFirst() {
                window.earlier(messageCount: source.count)
                #expect(window.range(messageCount: source.count) == expected)
            }
        }

        @Test(arguments: [false, true])
        func failedIgnoredOrAppendOnlyCompletionDoesNotChangeThePageOrScrollIdentity(appends: Bool) {
            let original = messages(81)
            var window = ChatConversationWindow()
            window.earliest()
            window.later(messageCount: original.count)
            let selected = window.range(messageCount: original.count)
            let updated = original + (appends ? [ChatMessage(id: "new", role: .assistant, text: "New")] : [])
            let resetsScroll = window.completeHistoryRequest(previousFirstMessageID: original.first?.id, messages: updated, selectionUnchanged: false)
            #expect(!resetsScroll)
            #expect(window.range(messageCount: updated.count) == selected)
        }

        @Test
        func laterNavigationDuringADelayedHistoryResultWinsAtCompletion() async throws {
            let original = messages(81)
            let earlier = ChatMessage(id: "earlier", role: .user, text: "Older")
            let updates = AsyncStream<[ChatMessage]>.makeStream()
            let loading = Task {
                var iterator = updates.stream.makeAsyncIterator()
                return await iterator.next()
            }
            var window = ChatConversationWindow()
            window.earliest()
            let requestingFirstID = original.first?.id
            // The result cannot arrive until after the reader moves to Later.
            window.later(messageCount: original.count)
            let selectedIDs = Array(original[window.range(messageCount: original.count)]).map(\.id)
            updates.continuation.yield([earlier] + original)
            updates.continuation.finish()
            let updated = try #require(await loading.value)
            let resetsScroll = window.completeHistoryRequest(previousFirstMessageID: requestingFirstID, messages: updated, selectionUnchanged: false)
            #expect(!resetsScroll)
            #expect(Array(updated[window.range(messageCount: updated.count)]).map(\.id) == selectedIDs)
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
