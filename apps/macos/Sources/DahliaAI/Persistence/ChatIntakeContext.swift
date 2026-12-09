import DahliaDomain
import DahliaFoundation
import DahliaStorage

package struct ChatIntakeContext: Equatable, Sendable {
    package let agent: AgentRecord
    package let sourceName: String
    package init(agent: AgentRecord, sourceName: String) { self.agent = agent
        self.sourceName = sourceName
    }
}
