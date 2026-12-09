import DahliaDomain
import Foundation
import GRDB

/// Task ownership and event acknowledgement commit with the launch and its worker approval policy.
package enum AgentTaskHandoff: Sendable {
    case open(agentID: String, title: String, instructions: String, eventIDs: [String])
    case continueTask(agentID: String, eventIDs: [String])

    func apply(threadID: String, in db: Database) throws {
        switch self {
        case let .open(agentID, title, instructions, eventIDs):
            try AgentInboxService.openTask(
                agentID: agentID, threadID: threadID, title: title, instructions: instructions, eventIDs: eventIDs, in: db
            )
        case let .continueTask(agentID, eventIDs):
            try AgentInboxService.continueTask(agentID: agentID, threadID: threadID, eventIDs: eventIDs, in: db)
        }
    }
}
