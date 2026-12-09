@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import SwiftUI
    import Testing
    @testable import Dahlia

    @MainActor
    struct ChatWindowViewTests {
        @Test
        func historySelectionUpdatesTheRepresentedWindowValue() async throws {
            let settings = TestChatFixtures.appSettings()
            let coordinator = ChatCoordinator(service: TestChatService(mode: .complete), settings: settings)
            let origin = coordinator.popOutDocked()
            var representedID: ChatSessionID? = origin
            let optionalBinding = Binding(get: { representedID }, set: {
                #expect(coordinator.detachedSessionIDs.contains(origin))
                representedID = $0
            })
            let binding = try #require(Binding(optionalBinding))
            let window = ChatWindowView(
                coordinator: coordinator, sidebarViewModel: SidebarViewModel(settings: settings), sessionID: binding
            )
            let selected = ChatThreadSummary(id: "selected", title: "Agent", updatedAt: .now)

            window.openHistory(selected)

            let selectedID = try #require(representedID)
            #expect(selectedID != origin)
            #expect(coordinator.session(for: selectedID)?.backendThreadID == selected.id)
            #expect(coordinator.detachedSessionIDs.contains(selectedID))
            window.openHistory(selected)
            #expect(representedID == selectedID)
            _ = await coordinator.openHistoryThread(selected, reattachDetachedSession: true)
            coordinator.detachedWindowClosed(sessionID: selectedID)
            #expect(coordinator.dockedSessionID == selectedID)
        }

        @Test
        func newChatUpdatesTheRepresentedWindowValue() {
            let settings = TestChatFixtures.appSettings()
            let coordinator = ChatCoordinator(service: TestChatService(mode: .complete), settings: settings)
            let origin = coordinator.popOutDocked()
            var representedID = origin
            let window = ChatWindowView(
                coordinator: coordinator, sidebarViewModel: SidebarViewModel(settings: settings),
                sessionID: Binding(get: { representedID }, set: {
                    #expect(coordinator.detachedSessionIDs.contains(origin))
                    representedID = $0
                })
            )

            window.startNewChat()

            #expect(representedID != origin)
            #expect(coordinator.session(for: representedID) != nil)
            #expect(coordinator.detachedSessionIDs.contains(representedID))
            #expect(!coordinator.detachedSessionIDs.contains(origin))
            coordinator.detachedWindowClosed(sessionID: representedID)
            #expect(coordinator.session(for: representedID) == nil)
        }
    }
#endif
