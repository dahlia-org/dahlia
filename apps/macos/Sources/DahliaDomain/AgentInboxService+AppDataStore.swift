import DahliaFoundation
import Foundation

package extension AgentInboxService {
    init(dbQueue: AppDataStore, agentID: String = "") {
        self.init(dbQueue: dbQueue.writer, agentID: agentID)
    }
}
