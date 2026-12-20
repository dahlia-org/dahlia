#if canImport(Testing)
    import DahliaFoundation
    import DahliaStorage
    import Foundation
    import Testing
    @testable import DahliaUI

    @MainActor
    struct ChatNavigationCommandTests {
        @Test
        func commandsWaitForHostAndRetainOrderAndRepeatedRequests() throws {
            let suite = "ChatNavigationCommandTests-\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            var opens = 0
            let navigation = MainWindowNavigation(openMainWindow: { opens += 1 }, settingsDefaults: defaults)
            navigation.openThread("thread")
            navigation.sendInNewChat("prompt")
            navigation.openThread("thread")
            #expect(opens == 3)
            let commands = navigation.takeChatCommands()
            #expect(commands.map(\.destination) == [.thread("thread"), .newChat("prompt"), .thread("thread")])
            #expect(Set(commands.map(\.id)).count == 3)
            #expect(navigation.pendingChatCommands.isEmpty)
            #expect(navigation.takeChatCommands().isEmpty)
        }

        @Test func agentURLsUseTheSameQueuedNavigationForChatAndFiles() throws {
            let opener = MainWindowOpener()
            let navigation = MainWindowNavigation(openMainWindow: {})
            opener.onOpenAgentLink = { navigation.enqueueChatCommand(.agentLink($0)) }
            let chat = try #require(AgentLink(directory: "analyst"))
            let file = try #require(AgentLink(directory: "analyst", filePath: "work/Accounts/evidence/meeting.md"))
            #expect(opener.handle(chat.url))
            #expect(opener.handle(file.url))
            #expect(navigation.takeChatCommands().map(\.destination) == [.agentLink(chat), .agentLink(file)])
            #expect(ChatWebSurface.decision(url: chat.url, isMainFrame: true, isLinkClick: true) == .open(chat.url))
            #expect(ChatWebSurface.decision(url: file.url, isMainFrame: true, isLinkClick: true) == .open(file.url))
        }

        @Test
        func agentSettingsDestinationRetainsAgentIdentity() throws {
            let suite = "ChatNavigationCommandTests-\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let navigation = MainWindowNavigation(settingsDefaults: defaults)
            let agent = AgentRecord(id: "agent", name: "Agent", directory: "agent", avatar: "", color: "", createdAt: .now, updatedAt: .now)
            navigation.openAgent(agent, showsSettings: true)
            #expect(navigation.takeChatCommands().map(\.destination) == [.agent(agent, showsSettings: true)])
        }
    }
#endif
