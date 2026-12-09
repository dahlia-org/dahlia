import DahliaFoundation
import Foundation
import GRDB

extension MeetingStatus: DatabaseValueConvertible {
    package static func fromDatabaseValue(_ dbValue: DatabaseValue) -> Self? {
        guard let rawValue = String.fromDatabaseValue(dbValue),
              let status = normalized(rawValue: rawValue)
        else {
            return nil
        }
        return status
    }

    package var databaseValue: DatabaseValue {
        rawValue.databaseValue
    }
}
