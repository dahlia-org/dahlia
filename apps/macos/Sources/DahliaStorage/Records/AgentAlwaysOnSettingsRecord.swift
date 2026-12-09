import DahliaFoundation
import Foundation
import GRDB

/// The account's always-on agent switch: paused stops every new run and every external write.
package struct AgentAlwaysOnSettingsRecord: Codable, Sendable {
    package var id = 1
    package var paused: Bool

    package init(
        id: Int = 1,
        paused: Bool
    ) {
        self.id = id
        self.paused = paused
    }
}

extension AgentAlwaysOnSettingsRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_always_on_settings"
}
