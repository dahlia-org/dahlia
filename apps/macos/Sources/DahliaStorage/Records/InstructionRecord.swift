import DahliaFoundation
import Foundation
import GRDB

extension InstructionRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "instructions"
}
