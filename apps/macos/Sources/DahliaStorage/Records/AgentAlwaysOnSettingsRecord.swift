import DahliaFoundation
import Foundation
import GRDB

extension AgentAlwaysOnSettingsRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_always_on_settings"
}
