import DahliaFoundation
import Foundation

/// User navigation requests wait for the main content host, including requests received during startup.
package struct ChatNavigationCommand: Identifiable {
    package enum Destination: Equatable {
        case agent(AgentRecord, showsSettings: Bool)
        case agentLink(AgentLink)
        case thread(String)
        case newChat(String)
    }

    package let id = UUID.v7()
    package let destination: Destination
}

package extension MainWindowNavigation {
    func openAgent(_ agent: AgentRecord, showsSettings: Bool = false) {
        enqueueChatCommand(.agent(agent, showsSettings: showsSettings))
    }

    func openThread(_ id: String) { enqueueChatCommand(.thread(id)) }
    func sendInNewChat(_ prompt: String) { enqueueChatCommand(.newChat(prompt)) }
}
