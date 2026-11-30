#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia

    @MainActor
    struct ChatMeetingDetailsPresentationTests {
        @Test
        func reopeningAfterDeletionNeverShowsThePreviousCard() async throws {
            let details = ChatMeetingDetailsPresentation()
            let id = UUID.v7()
            details.present(id, mode: .explicit)
            let first = try #require(details.request)
            await details.load(first) { _ in card(id: id) }
            guard case .loaded = details.state else {
                Issue.record("Expected the initial Meeting card")
                return
            }

            details.dismiss()
            #expect(!details.isPresented)
            guard case .closed = details.state else {
                Issue.record("Dismissal must discard loaded content")
                return
            }
            details.present(id, mode: .explicit)
            let second = try #require(details.request)
            #expect(second != first)
            guard case .loading = details.state else {
                Issue.record("A new presentation must wait for its own lookup")
                return
            }
            await details.load(second) { _ in nil }
            #expect(details.isPresented)
            #expect(details.isExplicit)
            guard case .unavailable = details.state else {
                Issue.record("A deleted Meeting must have a visible unavailable result")
                return
            }
            details.dismiss()
            #expect(!details.isPresented)
        }

        @Test(arguments: [ChatMeetingDetailsPresentation.Mode.hover, .explicit])
        func missingMeetingHasTheCorrectOutcome(mode: ChatMeetingDetailsPresentation.Mode) async throws {
            let details = ChatMeetingDetailsPresentation()
            details.present(.v7(), mode: mode)
            let request = try #require(details.request)
            await details.load(request) { _ in nil }
            if mode == .explicit {
                #expect(details.isPresented)
                guard case .unavailable = details.state else {
                    Issue.record("Explicit activation must report missing details")
                    return
                }
            } else {
                #expect(!details.isPresented)
                guard case .closed = details.state else {
                    Issue.record("A hover miss must dismiss")
                    return
                }
            }
        }

        @Test(arguments: [false, true])
        func lateCompletionCannotReachANewPresentation(reusesMeeting: Bool) async throws {
            let details = ChatMeetingDetailsPresentation()
            let id = UUID.v7()
            details.present(id, mode: .hover)
            let first = try #require(details.request)
            var continuation: CheckedContinuation<MeetingSidebarHoverCard?, Never>?
            let pending = Task {
                await details.load(first) { _ in
                    await withCheckedContinuation { continuation = $0 }
                }
            }
            defer {
                pending.cancel()
                continuation?.resume(returning: nil)
            }
            try #require(await pollUntil { continuation != nil })
            details.dismiss()
            details.present(reusesMeeting ? id : .v7(), mode: .explicit)
            let current = details.request
            continuation?.resume(returning: card(id: id))
            continuation = nil
            await pending.value

            #expect(details.request == current)
            guard case .loading = details.state else {
                Issue.record("A superseded lookup must not publish into a new presentation")
                return
            }
        }

        @Test
        func dismissalAndCancellationRejectALateCompletion() async throws {
            let details = ChatMeetingDetailsPresentation()
            let id = UUID.v7()
            details.present(id, mode: .explicit)
            let request = try #require(details.request)
            var continuation: CheckedContinuation<MeetingSidebarHoverCard?, Never>?
            let pending = Task {
                await details.load(request) { _ in
                    await withCheckedContinuation { continuation = $0 }
                }
            }
            defer {
                pending.cancel()
                continuation?.resume(returning: nil)
            }
            try #require(await pollUntil { continuation != nil })
            details.dismiss()
            pending.cancel()
            continuation?.resume(returning: card(id: id))
            continuation = nil
            await pending.value

            #expect(!details.isPresented)
            guard case .closed = details.state else {
                Issue.record("A dismissed request cannot restore its card")
                return
            }
        }

        @Test
        func explicitActivationRefreshesAnAlreadyVisibleHoverCard() async throws {
            let details = ChatMeetingDetailsPresentation()
            let id = UUID.v7()
            details.present(id, mode: .hover)
            let hover = try #require(details.request)
            await details.load(hover) { _ in card(id: id) }
            details.present(id, mode: .explicit)

            #expect(details.request != hover)
            #expect(details.isExplicit)
            guard case .loading = details.state else {
                Issue.record("Explicit activation must refresh even for the same visible Meeting")
                return
            }
        }

        private func card(id: UUID) -> MeetingSidebarHoverCard {
            MeetingSidebarHoverCard(
                item: MeetingSidebarItem(
                    meetingId: id, workspaceId: .v7(), projectId: nil, projectName: nil,
                    meetingName: "Planning", status: .ready, duration: 90, createdAt: .now, calendarEventTitle: nil
                ),
                description: "Meeting details", isActiveRecording: false, projectAppearance: nil
            )
        }
    }
#endif
